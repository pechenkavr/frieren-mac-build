package ping

import (
	"context"
	"encoding/json"
	"fmt"
	"net"
	"net/http"
	"net/url"
	"strings"
	"sync"
	"sync/atomic"
	"time"

	"frieren.vpn/core/configbuilder"
	"frieren.vpn/core/types"
	xnet "github.com/xtls/xray-core/common/net"
	"github.com/xtls/xray-core/common/session"
	core "github.com/xtls/xray-core/core"
	_ "github.com/xtls/xray-core/main/distro/all"
)

var (
	hostResolverMu sync.RWMutex
	hostResolverFn func(host string) []string
)

// SetHostResolver registers an OS-native hostname resolver (used on Android via
// InetAddress.getAllByName so mobile/cellular DNS works without /etc/resolv.conf).
func SetHostResolver(fn func(host string) []string) {
	hostResolverMu.Lock()
	hostResolverFn = fn
	hostResolverMu.Unlock()
}

func resolveViaHostCallback(host string) []string {
	hostResolverMu.RLock()
	fn := hostResolverFn
	hostResolverMu.RUnlock()
	if fn == nil {
		return nil
	}
	return fn(host)
}

// ResultCallback receives incremental latency updates as each node probe completes.
type ResultCallback func(nodeID int64, ms, done, total int)

// Batch measures latency across all requested nodes concurrently using one shared
// Xray instance (eliminating global dnsClient/obm races across concurrent core.New calls).
func Batch(ctx context.Context, req types.PingBatchRequest) types.PingBatchResult {
	return BatchWithProgress(ctx, req, nil)
}

// BatchWithProgress measures latency across nodes and emits each completed node via onResult.
func BatchWithProgress(ctx context.Context, req types.PingBatchRequest, onResult ResultCallback) types.PingBatchResult {
	timeout := time.Duration(req.TimeoutMs) * time.Millisecond
	if timeout <= 0 {
		timeout = 6 * time.Second
	}
	concurrency := req.Concurrency
	if concurrency <= 0 {
		concurrency = 8
	}
	testURL := req.TestURL
	if testURL == "" {
		testURL = "https://cp.cloudflare.com/generate_204"
	}

	total := len(req.Nodes)
	results := make(map[int64]int, total)
	if total == 0 {
		return types.PingBatchResult{Results: results}
	}

	var completed atomic.Int64
	notify := func(nodeID int64, ms int, countDone bool) {
		if onResult == nil {
			return
		}
		var done int
		if countDone {
			done = int(completed.Add(1))
		} else {
			done = int(completed.Load())
		}
		if done > total {
			done = total
		}
		onResult(nodeID, ms, done, total)
	}

	if req.PingType == "tcp" || req.PingType == "icmp" {
		runTCPBatch(ctx, req.Nodes, timeout, concurrency, req.DirectInterface, results, notify)
		return types.PingBatchResult{Results: results}
	}

	method := http.MethodGet
	if req.PingType == "proxy_head" {
		method = http.MethodHead
	}

	// Strict bounded DNS pre-resolution so a stalled resolver never blocks ping startup.
	dnsCtx, dnsCancel := context.WithTimeout(ctx, 4500*time.Millisecond)
	resolvedHosts := preResolveHosts(dnsCtx, testURL, req.Nodes, req.DirectInterface)
	dnsCancel()

	xrayCfg, entries, err := configbuilder.LoadMultiOutboundPingConfig(req.Nodes, resolvedHosts, req.DirectInterface, req.AllowInsecure)
	if err != nil {
		runTCPBatch(ctx, req.Nodes, timeout, concurrency, req.DirectInterface, results, notify)
		return types.PingBatchResult{Results: results}
	}

	inst, err := core.New(xrayCfg)
	if err != nil {
		runTCPBatch(ctx, req.Nodes, timeout, concurrency, req.DirectInterface, results, notify)
		return types.PingBatchResult{Results: results}
	}
	if err := inst.Start(); err != nil {
		closeCoreWithTimeout(inst, 600*time.Millisecond)
		runTCPBatch(ctx, req.Nodes, timeout, concurrency, req.DirectInterface, results, notify)
		return types.PingBatchResult{Results: results}
	}

	entryByID := make(map[int64]configbuilder.PingOutboundEntry, len(entries))
	for _, e := range entries {
		entryByID[e.NodeID] = e
	}

	var mu sync.Mutex
	sem := make(chan struct{}, concurrency)
	var wg sync.WaitGroup
	var failedRetry []types.NodeTarget

	for _, node := range req.Nodes {
		wg.Add(1)
		go func(n types.NodeTarget) {
			defer wg.Done()
			select {
			case sem <- struct{}{}:
				defer func() { <-sem }()
			case <-ctx.Done():
				mu.Lock()
				results[n.ID] = -1
				mu.Unlock()
				notify(n.ID, -1, true)
				return
			}

			entry, ok := entryByID[n.ID]
			var ms int
			if !ok {
				ms = -1
			} else {
				nodeCtx, nodeCancel := context.WithTimeout(ctx, timeout+2*time.Second)
				ms = measureViaSharedCore(nodeCtx, inst, entry.InboundTag, method, testURL, timeout)
				nodeCancel()
			}
			mu.Lock()
			results[n.ID] = ms
			if ms < 0 && ok && isHysteriaOutbound(n.OutboundJSON) {
				failedRetry = append(failedRetry, n)
			}
			mu.Unlock()
			notify(n.ID, ms, true)
		}(node)
	}

	workersDone := make(chan struct{})
	go func() {
		wg.Wait()
		close(workersDone)
	}()
	select {
	case <-workersDone:
	case <-ctx.Done():
		// Mark any unfinished nodes as -1 cleanly without blocking forever.
		mu.Lock()
		for _, n := range req.Nodes {
			if _, ok := results[n.ID]; !ok {
				results[n.ID] = -1
				notify(n.ID, -1, true)
			}
		}
		mu.Unlock()
	}

	closeCoreWithTimeout(inst, 700*time.Millisecond)

	// Hysteria2 shares a process-wide client cache keyed by host:port inside Xray;
	// verify up to a few failed Hysteria2 nodes concurrently in isolated cores with a short cap.
	if ctx.Err() == nil && len(failedRetry) > 0 {
		retrySem := make(chan struct{}, 2)
		var retryWg sync.WaitGroup
		retryTimeout := timeout
		if retryTimeout > 4*time.Second {
			retryTimeout = 4 * time.Second
		}
		for _, n := range failedRetry {
			if ctx.Err() != nil {
				break
			}
			retryWg.Add(1)
			go func(node types.NodeTarget) {
				defer retryWg.Done()
				select {
				case retrySem <- struct{}{}:
					defer func() { <-retrySem }()
				case <-ctx.Done():
					return
				}
				if ms := measureSingleIsolated(ctx, node, resolvedHosts, req.DirectInterface, req.AllowInsecure, method, testURL, retryTimeout); ms > 0 {
					mu.Lock()
					results[node.ID] = ms
					mu.Unlock()
					notify(node.ID, ms, false)
				}
			}(n)
		}
		retryDone := make(chan struct{})
		go func() {
			retryWg.Wait()
			close(retryDone)
		}()
		select {
		case <-retryDone:
		case <-ctx.Done():
		}
	}

	return types.PingBatchResult{Results: results}
}

func closeCoreWithTimeout(inst *core.Instance, maxWait time.Duration) {
	if inst == nil {
		return
	}
	done := make(chan struct{})
	go func() {
		_ = inst.Close()
		close(done)
	}()
	select {
	case <-done:
	case <-time.After(maxWait):
	}
}

func isHysteriaOutbound(raw json.RawMessage) bool {
	var ob map[string]any
	if err := json.Unmarshal(raw, &ob); err != nil {
		return false
	}
	p, _ := ob["protocol"].(string)
	return strings.EqualFold(p, "hysteria") || strings.EqualFold(p, "hysteria2")
}

func measureSingleIsolated(
	ctx context.Context,
	n types.NodeTarget,
	resolvedHosts map[string][]string,
	directIf string,
	allowInsecure bool,
	method, testURL string,
	timeout time.Duration,
) int {
	subTimeout := timeout
	if subTimeout > 5*time.Second {
		subTimeout = 5 * time.Second
	}
	subCtx, cancel := context.WithTimeout(ctx, subTimeout+time.Second)
	defer cancel()

	xrayCfg, entries, err := configbuilder.LoadMultiOutboundPingConfig([]types.NodeTarget{n}, resolvedHosts, directIf, allowInsecure)
	if err != nil || len(entries) == 0 {
		return -1
	}
	inst, err := core.New(xrayCfg)
	if err != nil {
		return -1
	}
	if err := inst.Start(); err != nil {
		closeCoreWithTimeout(inst, 500*time.Millisecond)
		return -1
	}
	defer closeCoreWithTimeout(inst, 500*time.Millisecond)
	return measureViaSharedCore(subCtx, inst, entries[0].InboundTag, method, testURL, subTimeout)
}

func runTCPBatch(
	ctx context.Context,
	nodes []types.NodeTarget,
	timeout time.Duration,
	concurrency int,
	directIf string,
	results map[int64]int,
	notify func(nodeID int64, ms int, countDone bool),
) {
	var mu sync.Mutex
	sem := make(chan struct{}, concurrency)
	var wg sync.WaitGroup
	for _, node := range nodes {
		wg.Add(1)
		go func(n types.NodeTarget) {
			defer wg.Done()
			select {
			case sem <- struct{}{}:
				defer func() { <-sem }()
			case <-ctx.Done():
				mu.Lock()
				results[n.ID] = -1
				mu.Unlock()
				notify(n.ID, -1, true)
				return
			}
			ms := tcpPing(ctx, n.Address, n.Port, timeout, directIf)
			mu.Lock()
			results[n.ID] = ms
			mu.Unlock()
			notify(n.ID, ms, true)
		}(node)
	}
	done := make(chan struct{})
	go func() {
		wg.Wait()
		close(done)
	}()
	select {
	case <-done:
	case <-ctx.Done():
	}
}

func measureViaSharedCore(
	ctx context.Context,
	inst *core.Instance,
	inboundTag, method, testURL string,
	timeout time.Duration,
) int {
	tr := &http.Transport{
		DisableKeepAlives: false,
		MaxIdleConns:      2,
		DialContext: func(c context.Context, network, addr string) (net.Conn, error) {
			dest, err := xnet.ParseDestination(network + ":" + addr)
			if err != nil {
				return nil, err
			}
			inCtx := session.ContextWithInbound(c, &session.Inbound{Tag: inboundTag})
			return core.Dial(inCtx, inst, dest)
		},
	}
	defer tr.CloseIdleConnections()

	client := &http.Client{Transport: tr, Timeout: timeout}

	// Request 1 warms up the proxy + TLS/QUIC tunnel; Request 2 refines HTTP RTT with a short cap.
	req1, err := http.NewRequestWithContext(ctx, method, testURL, nil)
	if err != nil {
		return -1
	}
	t1 := time.Now()
	resp1, err := client.Do(req1)
	if err != nil {
		return -1
	}
	_ = resp1.Body.Close()
	coldMs := int(time.Since(t1).Milliseconds())

	warmTimeout := timeout / 2
	if warmTimeout > 2500*time.Millisecond {
		warmTimeout = 2500 * time.Millisecond
	}
	if warmTimeout >= 800*time.Millisecond {
		warmCtx, warmCancel := context.WithTimeout(ctx, warmTimeout)
		req2, err2 := http.NewRequestWithContext(warmCtx, method, testURL, nil)
		if err2 == nil {
			t2 := time.Now()
			if resp2, doErr := client.Do(req2); doErr == nil {
				_ = resp2.Body.Close()
				warmCancel()
				warmMs := int(time.Since(t2).Milliseconds())
				if warmMs < 1 {
					warmMs = 1
				}
				return warmMs
			}
		}
		warmCancel()
	}
	if coldMs < 1 {
		coldMs = 1
	}
	return coldMs
}

func preResolveHosts(ctx context.Context, testURL string, nodes []types.NodeTarget, directIf string) map[string][]string {
	hosts := map[string][]string{}
	candidates := []string{}
	if u, err := url.Parse(testURL); err == nil && u.Hostname() != "" {
		candidates = append(candidates, u.Hostname())
	}
	for _, n := range nodes {
		if n.Address != "" {
			candidates = append(candidates, n.Address)
		}
	}

	unique := make([]string, 0, len(candidates))
	seen := map[string]struct{}{}
	for _, raw := range candidates {
		h := strings.TrimSpace(raw)
		if h == "" {
			continue
		}
		if _, dup := seen[h]; dup {
			continue
		}
		seen[h] = struct{}{}
		if net.ParseIP(h) != nil {
			continue
		}
		unique = append(unique, h)
	}
	if len(unique) == 0 {
		return hosts
	}

	var mu sync.Mutex
	var wg sync.WaitGroup
	sem := make(chan struct{}, 8)
	for _, host := range unique {
		wg.Add(1)
		go func(h string) {
			defer wg.Done()
			sem <- struct{}{}
			defer func() { <-sem }()

			v4s := resolveHostIPv4Multi(ctx, h, directIf)
			if len(v4s) > 0 {
				mu.Lock()
				hosts[h] = v4s
				mu.Unlock()
			}
		}(host)
	}
	done := make(chan struct{})
	go func() {
		wg.Wait()
		close(done)
	}()
	select {
	case <-done:
	case <-ctx.Done():
	}
	mu.Lock()
	out := make(map[string][]string, len(hosts))
	for k, v := range hosts {
		out[k] = v
	}
	mu.Unlock()
	return out
}

func resolveHostIPv4Multi(ctx context.Context, host, directIf string) []string {
	// 0. Prefer OS-native host callback (essential on Android 4G/LTE where Go has no /etc/resolv.conf
	// and cellular carriers frequently block external UDP/53 and DoH IPs).
	if hostIPs := resolveViaHostCallback(host); len(hostIPs) > 0 {
		var v4s []string
		for _, s := range hostIPs {
			if ip := net.ParseIP(strings.TrimSpace(s)); ip != nil && ip.To4() != nil {
				v4s = append(v4s, ip.To4().String())
			}
		}
		if len(v4s) > 0 {
			return v4s
		}
		return hostIPs
	}

	d := newDirectDialer(2*time.Second, directIf)

	// 1. Try system / default resolver first (fastest when OS DNS works).
	if currentProtector() == nil && directIf == "" {
		sysCtx, cancel := context.WithTimeout(ctx, 2*time.Second)
		ips, err := net.DefaultResolver.LookupIP(sysCtx, "ip4", host)
		cancel()
		if err == nil {
			if out := ipsToV4Strings(ips); len(out) > 0 {
				return out
			}
		}
	}

	// 2. Try multiple direct UDP resolvers (avoids single-server ISP blocks on 1.1.1.1:53).
	for _, dnsAddr := range []string{"8.8.8.8:53", "77.88.8.8:53", "1.1.1.1:53"} {
		if ctx.Err() != nil {
			break
		}
		r := &net.Resolver{
			PreferGo: true,
			Dial: func(dialCtx context.Context, network, _ string) (net.Conn, error) {
				return d.DialContext(dialCtx, network, dnsAddr)
			},
		}
		uCtx, cancel := context.WithTimeout(ctx, 1800*time.Millisecond)
		ips, err := r.LookupIP(uCtx, "ip4", host)
		cancel()
		if err == nil {
			if out := ipsToV4Strings(ips); len(out) > 0 {
				return out
			}
		}
	}

	// 3. Fallback: direct HTTPS DoH JSON resolution using literal resolver IPs (bypasses UDP/53 blocks and /etc/resolv.conf).
	for _, ep := range []struct {
		ipAddr string
		reqURL string
		host   string
	}{
		{"8.8.8.8:443", "https://dns.google/resolve?name=" + url.QueryEscape(host) + "&type=A", "dns.google"},
		{"1.1.1.1:443", "https://cloudflare-dns.com/dns-query?name=" + url.QueryEscape(host) + "&type=A", "cloudflare-dns.com"},
	} {
		if ctx.Err() != nil {
			break
		}
		tr := &http.Transport{
			DialContext: func(dialCtx context.Context, network, _ string) (net.Conn, error) {
				return d.DialContext(dialCtx, network, ep.ipAddr)
			},
		}
		client := &http.Client{Transport: tr, Timeout: 2500 * time.Millisecond}
		hReq, _ := http.NewRequestWithContext(ctx, http.MethodGet, ep.reqURL, nil)
		hReq.Host = ep.host
		hReq.Header.Set("Accept", "application/dns-json")
		resp, err := client.Do(hReq)
		if err == nil {
			var parsed struct {
				Answer []struct {
					Type int    `json:"type"`
					Data string `json:"data"`
				} `json:"Answer"`
			}
			_ = json.NewDecoder(resp.Body).Decode(&parsed)
			_ = resp.Body.Close()
			tr.CloseIdleConnections()
			var out []string
			for _, ans := range parsed.Answer {
				if ans.Type == 1 {
					if ip := net.ParseIP(strings.TrimSpace(ans.Data)); ip != nil && ip.To4() != nil {
						out = append(out, ip.To4().String())
					}
				}
			}
			if len(out) > 0 {
				return out
			}
		} else {
			tr.CloseIdleConnections()
		}
	}

	// 4. Last-resort OS fallback on Android/other if direct resolvers timed out.
	sysCtx, cancel := context.WithTimeout(ctx, 2*time.Second)
	defer cancel()
	if ips, err := net.DefaultResolver.LookupIP(sysCtx, "ip4", host); err == nil {
		return ipsToV4Strings(ips)
	}
	return nil
}

func ipsToV4Strings(ips []net.IP) []string {
	var out []string
	seen := map[string]struct{}{}
	for _, ip := range ips {
		if v4 := ip.To4(); v4 != nil {
			s := v4.String()
			if _, ok := seen[s]; !ok {
				seen[s] = struct{}{}
				out = append(out, s)
			}
		}
	}
	return out
}

func tcpPing(ctx context.Context, host string, port int, timeout time.Duration, directIf string) int {
	if host == "" || port <= 0 {
		return -1
	}
	d := newDirectDialer(timeout, directIf)
	start := time.Now()
	conn, err := d.DialContext(ctx, "tcp", net.JoinHostPort(host, fmt.Sprintf("%d", port)))
	if err != nil {
		return -1
	}
	_ = conn.Close()
	ms := int(time.Since(start).Milliseconds())
	if ms < 1 {
		ms = 1
	}
	return ms
}
