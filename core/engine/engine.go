package engine

import (
	"context"
	"encoding/json"
	"fmt"
	"net"
	"net/url"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"time"

	"frieren.vpn/core/configbuilder"
	"frieren.vpn/core/geo"
	"frieren.vpn/core/hy2"
	"frieren.vpn/core/singbox"
	"frieren.vpn/core/sysproxy"
	"frieren.vpn/core/types"
	xlog "github.com/xtls/xray-core/common/log"
	core "github.com/xtls/xray-core/core"
	"github.com/xtls/xray-core/features/stats"
	_ "github.com/xtls/xray-core/main/distro/all"
)

var (
	hostResolverMu sync.RWMutex
	hostResolverFn func(host string) []string
)

// SetHostResolver registers a host-native DNS resolver fallback for platforms
// without /etc/resolv.conf (such as Android over 4G/LTE).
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

// Callbacks receives live runtime events from the VPN engine.
type Callbacks interface {
	OnState(status types.VpnStatus)
	OnStats(st types.TrafficStats)
	OnLog(entry types.LogEntry)
}

// ProgressCallbacks is optionally implemented by Callbacks to receive download progress.
type ProgressCallbacks interface {
	OnDownloadProgress(p types.DownloadProgress)
}

// TunBridge abstracts OS-specific TUN packet forwarding to Xray's local SOCKS5/UDP inbound.
type TunBridge interface {
	Start(cfg types.StartRequest) error
	Stop() error
}

// OutboundInterfaceDetector is optionally implemented by TunBridge to report the
// physical default interface name before TUN routes are installed.
type OutboundInterfaceDetector interface {
	DetectOutboundInterface() string
}

// Engine manages Xray-core lifecycle, traffic counters, ring-buffer logs, and system proxy.
type Engine struct {
	mu          sync.Mutex
	cancelMu    sync.Mutex
	startCancel context.CancelFunc
	inst        *core.Instance
	sbRunner    *singbox.Runner
	tun         TunBridge
	cb          Callbacks
	status      types.VpnStatus
	cancel      context.CancelFunc
	logs          []types.LogEntry
	logMu         sync.Mutex
	lastStoppedAt time.Time
	geoDir        string
	geoUpdating   bool
}

type xrayLogBridge struct {
	eng *Engine
}

func (b xrayLogBridge) Handle(msg xlog.Message) {
	if b.eng == nil || msg == nil {
		return
	}
	if gm, ok := msg.(*xlog.GeneralMessage); ok && gm.Severity > xlog.Severity_Info {
		return
	}
	text := strings.TrimSpace(msg.String())
	if text == "" {
		return
	}
	level := "info"
	lower := strings.ToLower(text)
	if strings.Contains(lower, "[error]") {
		level = "error"
	} else if strings.Contains(lower, "[warning]") {
		level = "warn"
	}
	b.eng.AppendLog(level, "xray", text)
}

// New creates an Engine with optional callbacks and TUN bridge.
func New(cb Callbacks, tun TunBridge) *Engine {
	e := &Engine{
		cb:  cb,
		tun: tun,
		status: types.VpnStatus{
			State: types.StateDisconnected,
		},
		logs: make([]types.LogEntry, 0, 1024),
	}
	xlog.RegisterHandler(xrayLogBridge{eng: e})
	return e
}

// SetGeoDir configures Xray's geoip.dat / geosite.dat directory via XRAY_LOCATION_ASSET.
// GeoDir returns the configured directory for geoip.dat and geosite.dat.
func (e *Engine) GeoDir() string {
	e.mu.Lock()
	defer e.mu.Unlock()
	return e.geoDir
}

func (e *Engine) emitProgress(p types.DownloadProgress) {
	if pcb, ok := e.cb.(ProgressCallbacks); ok && pcb != nil {
		pcb.OnDownloadProgress(p)
	}
}

func (e *Engine) SetGeoDir(dir string) {
	if dir == "" {
		return
	}
	e.mu.Lock()
	e.geoDir = dir
	e.mu.Unlock()
	_ = os.Setenv("XRAY_LOCATION_ASSET", filepath.Clean(dir))
}

func (e *Engine) ensureGeoAssetsLocked(req *types.StartRequest) {
	dir := req.Routing.GeoDir
	if dir == "" {
		dir = e.geoDir
	}
	if dir == "" {
		return
	}
	req.Routing.GeoDir = dir
	_ = os.Setenv("XRAY_LOCATION_ASSET", filepath.Clean(dir))

	if !geo.NeedsUpdate(dir, req.Routing.GeoSiteURL, req.Routing.GeoIPURL) {
		return
	}

	if !e.geoUpdating {
		e.geoUpdating = true
		siteURL := req.Routing.GeoSiteURL
		ipURL := req.Routing.GeoIPURL
		e.AppendLog("info", "core", "Запускаем фоновое обновление geoip.dat и geosite.dat...")
		go func() {
			defer func() {
				e.mu.Lock()
				e.geoUpdating = false
				e.mu.Unlock()
			}()
			ctx, cancel := context.WithTimeout(context.Background(), 5*time.Minute)
			defer cancel()
			if err := geo.UpdateWithProgress(ctx, siteURL, ipURL, dir, e.emitProgress); err != nil {
				e.AppendLog("warn", "core", fmt.Sprintf("Фоновая загрузка geo-баз не удалась: %v", err))
			} else {
				e.AppendLog("info", "core", "Geo-базы (geoip.dat / geosite.dat) загружены и будут применены при переподключении")
			}
		}()
	}
}

func (e *Engine) cancelActiveStart() {
	e.cancelMu.Lock()
	cancel := e.startCancel
	e.cancelMu.Unlock()
	if cancel != nil {
		cancel()
	}
}

func (e *Engine) setActiveStartCancel(cancel context.CancelFunc) {
	e.cancelMu.Lock()
	e.startCancel = cancel
	e.cancelMu.Unlock()
}

// Start launches Xray-core and attaches TUN or System Proxy according to StartRequest.
func (e *Engine) Start(req types.StartRequest) error {
	e.cancelActiveStart()

	e.mu.Lock()
	defer e.mu.Unlock()

	startCtx, startCancel := context.WithTimeout(context.Background(), 22*time.Second)
	e.setActiveStartCancel(startCancel)
	defer func() {
		startCancel()
		e.setActiveStartCancel(nil)
	}()

	tunFDAdopted := false
	defer func() {
		if req.Tun.FD > 0 && !tunFDAdopted {
			_ = os.NewFile(uintptr(req.Tun.FD), "tun").Close()
		}
	}()

	if e.inst != nil || e.sbRunner != nil || (e.status.State != types.StateDisconnected && e.status.State != "") {
		_ = e.stopLocked()
	}
	// Enforce a minimum 250ms OS/WinTUN/NLA teardown settle window even across Restart() calls.
	if !e.lastStoppedAt.IsZero() {
		if wait := 250*time.Millisecond - time.Since(e.lastStoppedAt); wait > 0 {
			time.Sleep(wait)
		}
	}

	e.emitStateLocked(types.VpnStatus{
		State:      types.StateConnecting,
		NodeID:     req.NodeID,
		ServerName: req.ServerName,
		TunnelMode: req.TunnelMode,
	})

	// Sing-box external engine path (Desktop TUN with mixed stack + local mixed proxy)
	if req.TunnelMode == types.TunnelModeSingBox {
		_ = sysproxy.DisableIfLocal()
		e.preResolveTunHostsLocked(startCtx, &req)
		mixedPort := singbox.PickFreePort(req.Advanced.HTTPPort)
		clashPort := singbox.PickFreePort(0)
		sbCfg, sbErr := singbox.BuildConfig(req, mixedPort, clashPort)
		if sbErr != nil {
			e.emitErrorLocked("SINGBOX_CONFIG_ERROR", sbErr.Error())
			return sbErr
		}
		if err := e.checkStartAbortedLocked(startCtx, nil); err != nil {
			return err
		}
		var runner *singbox.Runner
		var runErr error
		runner, runErr = singbox.Start(
			startCtx,
			sbCfg,
			mixedPort,
			clashPort,
			e.AppendLog,
			func(st types.TrafficStats) {
				if e.cb != nil {
					e.cb.OnStats(st)
				}
			},
			func(errMsg string) {
				e.mu.Lock()
				defer e.mu.Unlock()
				if e.sbRunner == runner {
					e.sbRunner = nil
					sysproxy.SetOwnSingBoxPID(0)
					e.lastStoppedAt = time.Now()
					e.emitErrorLocked("SINGBOX_EXITED", errMsg)
				}
			},
		)
		if runErr != nil {
			e.emitErrorLocked("SINGBOX_START_ERROR", runErr.Error())
			return runErr
		}
		e.sbRunner = runner
		sysproxy.SetOwnSingBoxPID(runner.PID())
		e.emitStateLocked(types.VpnStatus{
			State:       types.StateConnected,
			ConnectedAt: time.Now().Unix(),
			NodeID:      req.NodeID,
			ServerName:  req.ServerName,
			TunnelMode:  req.TunnelMode,
			SocksPort:   mixedPort,
			HTTPPort:    mixedPort,
		})
		e.AppendLog("info", "core", fmt.Sprintf("Туннель Sing-box запущен (нода #%d, Mixed:%d)", req.NodeID, mixedPort))
		return nil
	}

	e.ensureGeoAssetsLocked(&req)

	isTunMode := req.TunnelMode == types.TunnelModeTun || req.TunnelMode == types.TunnelModeXrayTun
	if isTunMode {
		if req.Tun.FD <= 0 && req.Tun.OutboundInterface == "" {
			if det, ok := e.tun.(OutboundInterfaceDetector); ok {
				if physIf := det.DetectOutboundInterface(); physIf != "" {
					if _, ifErr := net.InterfaceByName(physIf); ifErr == nil {
						req.Tun.OutboundInterface = physIf
						e.AppendLog("info", "tun", fmt.Sprintf("Сокеты ядра привязаны к физическому интерфейсу: %s", physIf))
					}
				}
			}
		}
		e.preResolveTunHostsLocked(startCtx, &req)
	} else if req.TunnelMode == types.TunnelModeSystemProxy {
		e.preResolveTunHostsLocked(startCtx, &req)
	}

	if err := e.checkStartAbortedLocked(startCtx, nil); err != nil {
		return err
	}

	xrayCfg, cfgBytes, err := configbuilder.LoadXrayConfig(req)
	if err != nil {
		e.emitErrorLocked("XRAY_LOAD_ERROR", err.Error())
		return err
	}

	// Extract actual bound ports (in case requested 10808/10809 were occupied by another client)
	var builtCfg struct {
		Inbounds []struct {
			Tag  string `json:"tag"`
			Port int    `json:"port"`
		} `json:"inbounds"`
	}
	if jsonErr := json.Unmarshal(cfgBytes, &builtCfg); jsonErr == nil {
		for _, ib := range builtCfg.Inbounds {
			if ib.Tag == "socks-in" && ib.Port > 0 {
				req.Advanced.SocksPort = ib.Port
			} else if ib.Tag == "http-in" && ib.Port > 0 {
				req.Advanced.HTTPPort = ib.Port
			}
		}
	}

	inst, err := core.New(xrayCfg)
	if err != nil {
		e.emitErrorLocked("XRAY_INIT_ERROR", err.Error())
		return err
	}
	// Xray's app/log overrides the global log handler during core.New; re-attach our bridge.
	xlog.RegisterHandler(xrayLogBridge{eng: e})

	if err := inst.Start(); err != nil {
		closeXrayTunInbound(inst)
		_ = inst.Close()
		e.emitErrorLocked("XRAY_START_ERROR", err.Error())
		return err
	}
	xlog.RegisterHandler(xrayLogBridge{eng: e})

	if err := e.checkStartAbortedLocked(startCtx, inst); err != nil {
		return err
	}

	if req.TunnelMode == types.TunnelModeSystemProxy {
		httpPort := req.Advanced.HTTPPort
		if httpPort <= 0 {
			httpPort = 10809
		}
		if err := sysproxy.Enable(httpPort); err != nil {
			_ = inst.Close()
			e.emitErrorLocked("SYSPROXY_ERROR", err.Error())
			return err
		}
	} else if req.TunnelMode == types.TunnelModeXrayTun && e.tun != nil {
		_ = sysproxy.DisableIfLocal()
		type nativeTunConfigurator interface {
			ConfigureOnly(cfg types.StartRequest) error
		}
		if cfgOnly, ok := e.tun.(nativeTunConfigurator); ok {
			if err := cfgOnly.ConfigureOnly(req); err != nil {
				closeXrayTunInbound(inst)
				_ = inst.Close()
				e.emitErrorLocked("TUN_START_ERROR", err.Error())
				return err
			}
		}
	} else if req.TunnelMode == types.TunnelModeTun && e.tun != nil {
		_ = sysproxy.DisableIfLocal()
		tunFDAdopted = true
		if err := e.tun.Start(req); err != nil {
			_ = inst.Close()
			e.emitErrorLocked("TUN_START_ERROR", err.Error())
			return err
		}
	}

	if err := startCtx.Err(); err != nil {
		if e.tun != nil {
			_ = e.tun.Stop()
		}
		_ = sysproxy.DisableIfLocal()
		closeXrayTunInbound(inst)
		_ = inst.Close()
		hy2.CloseAll()
		return e.handleAbortedStartErrLocked(err)
	}

	ctx, cancel := context.WithCancel(context.Background())
	e.inst = inst
	e.cancel = cancel

	socksPort := req.Advanced.SocksPort
	if socksPort <= 0 {
		socksPort = 10808
	}
	httpPort := req.Advanced.HTTPPort
	if httpPort <= 0 {
		httpPort = 10809
	}

	e.emitStateLocked(types.VpnStatus{
		State:       types.StateConnected,
		ConnectedAt: time.Now().Unix(),
		NodeID:      req.NodeID,
		ServerName:  req.ServerName,
		TunnelMode:  req.TunnelMode,
		SocksPort:   socksPort,
		HTTPPort:    httpPort,
	})
	e.AppendLog("info", "core", fmt.Sprintf("Туннель запущен (режим: %s, нода #%d, SOCKS:%d, HTTP:%d)", req.TunnelMode, req.NodeID, socksPort, httpPort))

	go e.statsLoop(ctx, inst)
	return nil
}

func (e *Engine) checkStartAbortedLocked(ctx context.Context, inst *core.Instance) error {
	if err := ctx.Err(); err != nil {
		if inst != nil {
			closeXrayTunInbound(inst)
			_ = inst.Close()
		}
		return e.handleAbortedStartErrLocked(err)
	}
	return nil
}

func (e *Engine) handleAbortedStartErrLocked(err error) error {
	if err == context.Canceled {
		e.emitStateLocked(types.VpnStatus{State: types.StateDisconnected})
		e.AppendLog("info", "core", "Подключение отменено")
		return fmt.Errorf("подключение отменено")
	}
	e.emitErrorLocked("CONNECT_TIMEOUT", "Превышено время запуска туннеля")
	return fmt.Errorf("превышено время запуска туннеля: %w", err)
}

// Stop shuts down the active Xray instance, TUN bridge, and Windows System Proxy.
func (e *Engine) Stop() error {
	e.cancelActiveStart()
	e.mu.Lock()
	defer e.mu.Unlock()
	return e.stopLocked()
}

// Restart cleanly stops and starts with a new configuration.
func (e *Engine) Restart(req types.StartRequest) error {
	if err := e.Stop(); err != nil {
		return err
	}
	return e.Start(req)
}

// Status returns a snapshot of the current VPN status.
func (e *Engine) Status() types.VpnStatus {
	e.mu.Lock()
	defer e.mu.Unlock()
	return e.status
}

// ActiveOutboundInterface returns the detected physical outbound interface name (if available).
func (e *Engine) ActiveOutboundInterface() string {
	if det, ok := e.tun.(OutboundInterfaceDetector); ok {
		return det.DetectOutboundInterface()
	}
	return ""
}

// RecentLogs returns up to the last 1000 buffered log entries.
func (e *Engine) RecentLogs() []types.LogEntry {
	e.logMu.Lock()
	defer e.logMu.Unlock()
	out := make([]types.LogEntry, len(e.logs))
	copy(out, e.logs)
	return out
}

// AppendLog records a log entry in the ring buffer and notifies listeners.
func (e *Engine) AppendLog(level, source, message string) {
	entry := types.LogEntry{
		Timestamp: time.Now().Unix(),
		Level:     level,
		Source:    source,
		Message:   message,
	}
	e.logMu.Lock()
	if len(e.logs) >= 500 {
		copy(e.logs, e.logs[1:])
		e.logs[len(e.logs)-1] = entry
	} else {
		e.logs = append(e.logs, entry)
	}
	e.logMu.Unlock()

	if e.cb != nil {
		e.cb.OnLog(entry)
	}
}

func (e *Engine) stopLocked() error {
	if e.status.State == types.StateDisconnected && e.inst == nil && e.sbRunner == nil {
		_ = sysproxy.DisableIfLocal()
		return nil
	}

	e.emitStateLocked(types.VpnStatus{
		State:      types.StateDisconnecting,
		NodeID:     e.status.NodeID,
		ServerName: e.status.ServerName,
	})
	if e.cancel != nil {
		e.cancel()
		e.cancel = nil
	}
	if e.sbRunner != nil {
		_ = e.sbRunner.Stop()
		e.sbRunner = nil
		sysproxy.SetOwnSingBoxPID(0)
	}
	if e.tun != nil {
		_ = e.tun.Stop()
	}
	_ = sysproxy.DisableIfLocal()

	if e.inst != nil {
		closeXrayTunInbound(e.inst)
		_ = e.inst.Close()
		e.inst = nil
	}
	hy2.CloseAll()
	e.lastStoppedAt = time.Now()

	e.emitStateLocked(types.VpnStatus{State: types.StateDisconnected})
	e.AppendLog("info", "core", "Туннель остановлен")
	return nil
}

func (e *Engine) statsLoop(ctx context.Context, inst *core.Instance) {
	const (
		activeInterval = 2 * time.Second
		idleInterval   = 4 * time.Second
	)
	currentInterval := activeInterval
	ticker := time.NewTicker(currentInterval)
	defer ticker.Stop()

	sm, _ := inst.GetFeature(stats.ManagerType()).(stats.Manager)
	var lastRx, lastTx, lastDirectRx, lastDirectTx int64
	lastTick := time.Now()
	idleTicks := 0
	idleBroadcasted := false

	for {
		select {
		case <-ctx.Done():
			return
		case now := <-ticker.C:
			if sm == nil {
				continue
			}
			elapsedSec := now.Sub(lastTick).Seconds()
			if elapsedSec < 0.25 {
				elapsedSec = currentInterval.Seconds()
			}
			lastTick = now

			var rxTotal, txTotal, directRx, directTx int64
			if c := sm.GetCounter("outbound>>>proxy>>>traffic>>>downlink"); c != nil {
				rxTotal = c.Value()
			}
			if c := sm.GetCounter("outbound>>>proxy>>>traffic>>>uplink"); c != nil {
				txTotal = c.Value()
			}
			if c := sm.GetCounter("outbound>>>direct>>>traffic>>>downlink"); c != nil {
				directRx = c.Value()
			}
			if c := sm.GetCounter("outbound>>>direct>>>traffic>>>uplink"); c != nil {
				directTx = c.Value()
			}
			rxDelta := rxTotal - lastRx
			txDelta := txTotal - lastTx
			if rxDelta < 0 {
				rxDelta = 0
			}
			if txDelta < 0 {
				txDelta = 0
			}
			rxBps := int64(float64(rxDelta) / elapsedSec)
			txBps := int64(float64(txDelta) / elapsedSec)
			directChanged := directRx != lastDirectRx || directTx != lastDirectTx
			lastRx = rxTotal
			lastTx = txTotal
			lastDirectRx = directRx
			lastDirectTx = directTx

			if rxBps == 0 && txBps == 0 && !directChanged {
				idleTicks++
				if idleTicks >= 3 && currentInterval != idleInterval {
					currentInterval = idleInterval
					ticker.Reset(currentInterval)
				}
				if idleBroadcasted {
					continue
				}
				idleBroadcasted = true
			} else {
				idleTicks = 0
				idleBroadcasted = false
				if currentInterval != activeInterval {
					currentInterval = activeInterval
					ticker.Reset(currentInterval)
				}
			}

			if e.cb != nil {
				e.cb.OnStats(types.TrafficStats{
					RxBps:         rxBps,
					TxBps:         txBps,
					RxTotal:       rxTotal,
					TxTotal:       txTotal,
					DirectRxTotal: directRx,
					DirectTxTotal: directTx,
				})
			}
		}
	}
}

func (e *Engine) emitStateLocked(st types.VpnStatus) {
	e.status = st
	if e.cb != nil {
		e.cb.OnState(st)
	}
}

func (e *Engine) emitErrorLocked(code, msg string) {
	e.AppendLog("error", "core", fmt.Sprintf("[%s] %s", code, msg))
	e.emitStateLocked(types.VpnStatus{
		State:     types.StateError,
		ErrorCode: code,
		ErrorMsg:  msg,
	})
}

func (e *Engine) preResolveTunHostsLocked(parent context.Context, req *types.StartRequest) {
	candidates := []string{}
	if host := extractOutboundHost(req.OutboundJSON); host != "" {
		candidates = append(candidates, host)
	}
	if req.DNS.RemoteDomain != "" && net.ParseIP(strings.TrimSpace(req.DNS.RemoteIP)) == nil {
		if u, err := url.Parse(req.DNS.RemoteDomain); err == nil && u.Hostname() != "" {
			candidates = append(candidates, u.Hostname())
		} else if !strings.Contains(req.DNS.RemoteDomain, "/") {
			candidates = append(candidates, req.DNS.RemoteDomain)
		}
	}
	if req.DNS.DomesticDomain != "" && net.ParseIP(strings.TrimSpace(req.DNS.DomesticIP)) == nil {
		if u, err := url.Parse(req.DNS.DomesticDomain); err == nil && u.Hostname() != "" {
			candidates = append(candidates, u.Hostname())
		} else if !strings.Contains(req.DNS.DomesticDomain, "/") {
			candidates = append(candidates, req.DNS.DomesticDomain)
		}
	}
	if len(candidates) == 0 {
		return
	}
	if req.DNS.ResolvedHosts == nil {
		req.DNS.ResolvedHosts = map[string][]string{}
	}
	seen := map[string]struct{}{}
	for _, host := range candidates {
		if parent.Err() != nil {
			return
		}
		h := strings.TrimSpace(host)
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
		var v4s []string
		if hostIPs := resolveViaHostCallback(h); len(hostIPs) > 0 {
			for _, s := range hostIPs {
				if ip := net.ParseIP(strings.TrimSpace(s)); ip != nil && ip.To4() != nil {
					v4s = append(v4s, ip.To4().String())
				}
			}
			if len(v4s) == 0 {
				v4s = append(v4s, hostIPs...)
			}
		}
		var err error
		if len(v4s) == 0 {
			dnsCtx, cancel := context.WithTimeout(parent, 3*time.Second)
			var addrs []net.IPAddr
			addrs, err = net.DefaultResolver.LookupIPAddr(dnsCtx, h)
			cancel()
			if err == nil {
				for _, a := range addrs {
					if v4 := a.IP.To4(); v4 != nil {
						v4s = append(v4s, v4.String())
					}
				}
			}
		}
		if len(v4s) == 0 {
			for _, dnsSrv := range []string{"8.8.8.8:53", "77.88.8.8:53", "1.1.1.1:53"} {
				r := &net.Resolver{
					PreferGo: true,
					Dial: func(dCtx context.Context, network, _ string) (net.Conn, error) {
						return (&net.Dialer{Timeout: 2 * time.Second}).DialContext(dCtx, network, dnsSrv)
					},
				}
				rCtx, rCancel := context.WithTimeout(parent, 2*time.Second)
				ips, rErr := r.LookupIP(rCtx, "ip4", h)
				rCancel()
				if rErr == nil {
					for _, ip := range ips {
						if v4 := ip.To4(); v4 != nil {
							v4s = append(v4s, v4.String())
						}
					}
					if len(v4s) > 0 {
						break
					}
				}
			}
		}
		if len(v4s) == 0 {
			e.AppendLog("warn", "tun", fmt.Sprintf("Пред-резолв %s не удался: %v", h, err))
			continue
		}
		if len(v4s) > 0 {
			req.DNS.ResolvedHosts[h] = v4s
			e.AppendLog("info", "tun", fmt.Sprintf("DNS пред-резолв: %s -> %s", h, strings.Join(v4s, ", ")))
		}
	}
}

func extractOutboundHost(raw json.RawMessage) string {
	var ob map[string]any
	if err := json.Unmarshal(raw, &ob); err != nil {
		return ""
	}
	settings, _ := ob["settings"].(map[string]any)
	if settings == nil {
		return ""
	}
	for _, key := range []string{"vnext", "servers"} {
		if arr, ok := settings[key].([]any); ok && len(arr) > 0 {
			if m, ok := arr[0].(map[string]any); ok {
				if addr, _ := m["address"].(string); addr != "" {
					return addr
				}
			}
		}
	}
	addr, _ := settings["address"].(string)
	if addr != "" {
		return addr
	}
	if peers, ok := settings["peers"].([]any); ok && len(peers) > 0 {
		if m, ok := peers[0].(map[string]any); ok {
			if ep, _ := m["endpoint"].(string); ep != "" {
				if h, _, err := net.SplitHostPort(ep); err == nil {
					return h
				}
			}
		}
	}
	return ""
}
