package mobile

import (
	"context"
	"encoding/json"
	"runtime"
	"strings"
	"sync"
	"syscall"
	"time"

	"frieren.vpn/core/engine"
	"frieren.vpn/core/geo"
	"frieren.vpn/core/parser"
	"frieren.vpn/core/ping"
	"frieren.vpn/core/subscription"
	"frieren.vpn/core/tun"
	"frieren.vpn/core/types"
	xraycore "github.com/xtls/xray-core/core"
	"github.com/xtls/xray-core/transport/internet"
)

// CoreCallback is implemented on Android (Kotlin) and iOS (Swift) to receive
// runtime events and protect outbound sockets from looping back into TUN.
type CoreCallback interface {
	OnState(statusJSON string)
	OnStats(statsJSON string)
	OnLog(logJSON string)
	OnProgress(progressJSON string)
	ProtectSocket(fd int) bool
}

// ProgressCallback receives download progress events even before FrierenVpnService starts.
type ProgressCallback interface {
	OnProgress(progressJSON string)
}

// HostResolver resolves domain names using the OS native DNS stack (Android netd).
type HostResolver interface {
	ResolveHost(host string) string
}

var (
	once   sync.Once
	eng    *engine.Engine
	cbMu   sync.RWMutex
	appCB  CoreCallback
	progMu sync.RWMutex
	progCB ProgressCallback
)

type callbackAdapter struct{}

func (callbackAdapter) OnState(status types.VpnStatus) {
	cbMu.RLock()
	cb := appCB
	cbMu.RUnlock()
	if cb != nil {
		b, _ := json.Marshal(status)
		cb.OnState(string(b))
	}
}

func (callbackAdapter) OnStats(st types.TrafficStats) {
	cbMu.RLock()
	cb := appCB
	cbMu.RUnlock()
	if cb != nil {
		b, _ := json.Marshal(st)
		cb.OnStats(string(b))
	}
}

func (callbackAdapter) OnLog(entry types.LogEntry) {
	cbMu.RLock()
	cb := appCB
	cbMu.RUnlock()
	if cb != nil {
		b, _ := json.Marshal(entry)
		cb.OnLog(string(b))
	}
}

func (callbackAdapter) OnDownloadProgress(p types.DownloadProgress) {
	emitProgress(p)
}

func emitProgress(p types.DownloadProgress) {
	b, _ := json.Marshal(p)
	emitRawProgress(string(b))
}

func emitPingResult(ev types.PingResultEvent) {
	b, _ := json.Marshal(ev)
	emitRawProgress(string(b))
}

func emitRawProgress(raw string) {
	progMu.RLock()
	pcb := progCB
	progMu.RUnlock()
	if pcb != nil {
		pcb.OnProgress(raw)
	}

	cbMu.RLock()
	cb := appCB
	cbMu.RUnlock()
	if cb != nil {
		cb.OnProgress(raw)
	}
}

func ensureInit() *engine.Engine {
	once.Do(func() {
		protectFD := func(fd uintptr) {
			cbMu.RLock()
			cb := appCB
			cbMu.RUnlock()
			if cb != nil {
				cb.ProtectSocket(int(fd))
			}
		}
		ping.SetSocketProtector(protectFD)
		_ = internet.RegisterDialerController(func(network, address string, conn syscall.RawConn) error {
			cbMu.RLock()
			cb := appCB
			cbMu.RUnlock()
			if cb == nil {
				return nil
			}
			return conn.Control(protectFD)
		})
		adapter := callbackAdapter{}
		var bridge *tun.Bridge
		bridge = tun.NewBridge(func(level, source, msg string) {
			if eng != nil {
				eng.AppendLog(level, source, msg)
			}
		})
		_ = bridge
		eng = engine.New(adapter, bridge)
	})
	return eng
}

// SetCallback registers the host platform callback handler.
func SetCallback(cb CoreCallback) {
	ensureInit()
	cbMu.Lock()
	appCB = cb
	cbMu.Unlock()
}

// ClearCallback removes the active host callback when the VPN service is destroyed.
func ClearCallback() {
	cbMu.Lock()
	appCB = nil
	cbMu.Unlock()
}

// SetProgressCallback registers a UI-lifetime callback for download progress events.
func SetProgressCallback(cb ProgressCallback) {
	ensureInit()
	progMu.Lock()
	progCB = cb
	progMu.Unlock()
}

// SetHostResolver registers an Android-native hostname resolver for ping & tunnel startup.
func SetHostResolver(r HostResolver) {
	if r == nil {
		ping.SetHostResolver(nil)
		engine.SetHostResolver(nil)
		return
	}
	fn := func(host string) []string {
		raw := strings.TrimSpace(r.ResolveHost(host))
		if raw == "" {
			return nil
		}
		var out []string
		for _, part := range strings.Split(raw, ",") {
			if p := strings.TrimSpace(part); p != "" {
				out = append(out, p)
			}
		}
		return out
	}
	ping.SetHostResolver(fn)
	engine.SetHostResolver(fn)
}

// SetGeoDir sets the directory containing geosite.dat and geoip.dat.
func SetGeoDir(dir string) {
	ensureInit().SetGeoDir(dir)
}

// StartVPN starts Xray-core and TUN forwarding from a StartRequest JSON string.
func StartVPN(requestJSON string) string {
	e := ensureInit()
	var req types.StartRequest
	if err := json.Unmarshal([]byte(requestJSON), &req); err != nil {
		return marshalError(err.Error())
	}
	if err := e.Start(req); err != nil {
		return marshalError(err.Error())
	}
	b, _ := json.Marshal(e.Status())
	return string(b)
}

// StopVPN stops the active VPN tunnel.
func StopVPN() string {
	e := ensureInit()
	if err := e.Stop(); err != nil {
		return marshalError(err.Error())
	}
	b, _ := json.Marshal(e.Status())
	return string(b)
}

// GetStatus returns current VpnStatus JSON.
func GetStatus() string {
	b, _ := json.Marshal(ensureInit().Status())
	return string(b)
}

// RecentLogs returns up to 1000 recent LogEntry items as JSON array.
func RecentLogs() string {
	b, _ := json.Marshal(ensureInit().RecentLogs())
	return string(b)
}

// ParseInput parses arbitrary links, subscriptions, routing JSON, or deep-links.
func ParseInput(rawInput, localHWID string) string {
	res := parser.ParseInput(rawInput, localHWID)
	b, _ := json.Marshal(res)
	return string(b)
}

// CoreVersion returns embedded Core and Xray-core versions and geo asset status as JSON.
func CoreVersion() string {
	geoDir := ensureInit().GeoDir()
	ipOk, siteOk, ipSz, siteSz := geo.Status(geoDir)
	b, _ := json.Marshal(types.CoreVersionInfo{
		Version:       "1.0.0",
		XrayVersion:   xraycore.Version(),
		TunVersion:    "tun2socks v2.7.0; VpnService",
		OsInfo:        runtime.GOOS + " " + runtime.GOARCH,
		GeoDir:        geoDir,
		GeoIPExists:   ipOk,
		GeoSiteExists: siteOk,
		GeoIPSize:     ipSz,
		GeoSiteSize:   siteSz,
	})
	return string(b)
}

// FetchSubscription fetches a subscription URL with Happ-compatible headers.
func FetchSubscription(requestJSON string) string {
	var req types.FetchSubscriptionRequest
	if err := json.Unmarshal([]byte(requestJSON), &req); err != nil {
		return marshalError(err.Error())
	}
	ctx, cancel := context.WithTimeout(context.Background(), 25*time.Second)
	defer cancel()
	res, err := subscription.FetchWithProgress(ctx, req, emitProgress)
	if err != nil {
		return marshalError(err.Error())
	}
	b, _ := json.Marshal(res)
	return string(b)
}

// PingBatch probes latency of multiple nodes concurrently and streams per-node updates.
func PingBatch(requestJSON string) string {
	var req types.PingBatchRequest
	if err := json.Unmarshal([]byte(requestJSON), &req); err != nil {
		return marshalError(err.Error())
	}
	perTimeout := time.Duration(req.TimeoutMs) * time.Millisecond
	if perTimeout <= 0 {
		perTimeout = 6000 * time.Millisecond
	}
	conc := req.Concurrency
	if conc <= 0 {
		conc = 8
	}
	waves := (len(req.Nodes) + conc - 1) / conc
	if waves < 1 {
		waves = 1
	}
	// Bounded budget for DNS pre-resolve + waves so mobile UI never appears stuck infinitely.
	budget := 6*time.Second + time.Duration(waves)*(perTimeout+1500*time.Millisecond)
	if budget < 20*time.Second {
		budget = 20 * time.Second
	}
	if budget > 42*time.Second {
		budget = 42 * time.Second
	}
	ctx, cancel := context.WithTimeout(context.Background(), budget)
	defer cancel()
	res := ping.BatchWithProgress(ctx, req, func(nodeID int64, ms, done, total int) {
		emitPingResult(types.PingResultEvent{
			Task:      "ping_result",
			NodeID:    nodeID,
			Ms:        ms,
			DoneCount: done,
			Total:     total,
		})
	})
	b, _ := json.Marshal(res)
	return string(b)
}

// UpdateGeoFiles downloads geosite.dat and geoip.dat into targetDir.
func UpdateGeoFiles(geositeURL, geoipURL, targetDir string) string {
	if targetDir == "" {
		targetDir = ensureInit().GeoDir()
	}
	ctx, cancel := context.WithTimeout(context.Background(), 120*time.Second)
	defer cancel()
	if err := geo.UpdateWithProgress(ctx, geositeURL, geoipURL, targetDir, emitProgress); err != nil {
		return marshalError(err.Error())
	}
	return `{"updated":true}`
}

func marshalError(msg string) string {
	b, _ := json.Marshal(map[string]string{"error": msg})
	return string(b)
}
