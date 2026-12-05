package ping

import (
	"context"
	"fmt"
	"net"
	"net/http"
	"net/url"
	"strings"
	"sync"
	"time"

	"frieren.vpn/core/configbuilder"
	"frieren.vpn/core/types"
	xnet "github.com/xtls/xray-core/common/net"
	"github.com/xtls/xray-core/common/session"
	core "github.com/xtls/xray-core/core"
	_ "github.com/xtls/xray-core/main/distro/all"
)

// Batch measures latency across all requested nodes concurrently using one shared
// Xray instance (eliminating global dnsClient/obm races across concurrent core.New calls).
func Batch(ctx context.Context, req types.PingBatchRequest) types.PingBatchResult {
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

	results := make(map[int64]int, len(req.Nodes))
	if len(req.Nodes) == 0 {
		return types.PingBatchResult{Results: results}
	}

	if req.PingType == "tcp" || req.PingType == "icmp" {
		runTCPBatch(ctx, req.Nodes, timeout, concurrency, req.DirectInterface, results)
		return types.PingBatchResult{Results: results}
	}

	method := http.MethodGet
	if req.PingType == "proxy_head" {
		method = http.MethodHead
	}

	resolvedHosts := preResolveHosts(ctx, testURL, req.Nodes, req.DirectInterface)
	xrayCfg, entries, err := configbuilder.LoadMultiOutboundPingConfig(req.Nodes, resolvedHosts, req.DirectInterface, req.AllowInsecure)
	if err != nil {
		runTCPBatch(ctx, req.Nodes, timeout, concurrency, req.DirectInterface, results)
		return types.PingBatchResult{Results: results}
	}

	inst, err := core.New(xrayCfg)
	if err != nil {
		runTCPBatch(ctx, req.Nodes, timeout, concurrency, req.DirectInterface, results)
		return types.PingBatchResult{Results: results}
	}
	if err := inst.Start(); err != nil {
		_ = inst.Close()
		runTCPBatch(ctx, req.Nodes, timeout, concurrency, req.DirectInterface, results)
		return types.PingBatchResult{Results: results}
	}
	defer inst.Close()

	entryByID := make(map[int64]configbuilder.PingOutboundEntry, len(entries))
	for _, e := range entries {
		entryByID[e.NodeID] = e
	}

	var mu sync.Mutex
	sem := make(chan struct{}, concurrency)
	var wg sync.WaitGroup

	for _, node := range req.Nodes {
		wg.Add(1)
		go func(n types.NodeTarget) {
			defer wg.Done()
			sem <- struct{}{}
			defer func() { <-sem }()

			entry, ok := entryByID[n.ID]
			var ms int
			if !ok {
				ms = tcpPing(ctx, n.Address, n.Port, timeout, req.DirectInterface)
			} else {
				ms = measureViaSharedCore(ctx, inst, entry.InboundTag, method, testURL, timeout)
			}
			mu.Lock()
			results[n.ID] = ms
			mu.Unlock()
		}(node)
	}
	wg.Wait()

	return types.PingBatchResult{Results: results}
}

func runTCPBatch(
	ctx context.Context,
	nodes []types.NodeTarget,
	timeout time.Duration,
	concurrency int,
	directIf string,
	results map[int64]int,
) {
	var mu sync.Mutex
	sem := make(chan struct{}, concurrency)
	var wg sync.WaitGroup
	for _, node := range nodes {
		wg.Add(1)
		go func(n types.NodeTarget) {
			defer wg.Done()
			sem <- struct{}{}
			defer func() { <-sem }()
			ms := tcpPing(ctx, n.Address, n.Port, timeout, directIf)
			mu.Lock()
			results[n.ID] = ms
			mu.Unlock()
		}(node)
	}
	wg.Wait()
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

	// Request 1 warms up the proxy + TLS tunnel; Request 2 measures single HTTP RTT.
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

	if req2, err := http.NewRequestWithContext(ctx, method, testURL, nil); err == nil {
		t2 := time.Now()
		if resp2, err2 := client.Do(req2); err2 == nil {
			_ = resp2.Body.Close()
			warmMs := int(time.Since(t2).Milliseconds())
			if warmMs < 1 {
				warmMs = 1
			}
			return warmMs
		}
	}
	if coldMs < 1 {
		coldMs = 1
	}
	return coldMs
}

func preResolveHosts(ctx context.Context, testURL string, nodes []types.NodeTarget, directIf string) map[string][]string {
	hosts := map[string][]string{}
	var resolver *net.Resolver
	if currentProtector() != nil || directIf != "" {
		d := newDirectDialer(3*time.Second, directIf)
		resolver = &net.Resolver{
			PreferGo: true,
			Dial: func(dialCtx context.Context, network, address string) (net.Conn, error) {
				target := address
				if currentProtector() != nil {
					target = "1.1.1.1:53"
				}
				return d.DialContext(dialCtx, network, target)
			},
		}
	}
	candidates := []string{}
	if u, err := url.Parse(testURL); err == nil && u.Hostname() != "" {
		candidates = append(candidates, u.Hostname())
	}
	for _, n := range nodes {
		if n.Address != "" {
			candidates = append(candidates, n.Address)
		}
	}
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
		var (
			ips []net.IP
			err error
		)
		if resolver != nil {
			ips, err = resolver.LookupIP(ctx, "ip4", h)
		} else {
			ips, err = net.LookupIP(h)
		}
		if err != nil {
			continue
		}
		var v4s []string
		for _, ip := range ips {
			if v4 := ip.To4(); v4 != nil {
				v4s = append(v4s, v4.String())
			}
		}
		if len(v4s) > 0 {
			hosts[h] = v4s
		}
	}
	return hosts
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
