package ipc

import (
	"bufio"
	"bytes"
	"context"
	"encoding/json"
	"io"
	"net"
	"os"
	"os/exec"
	"runtime"
	"sync"

	"frieren.vpn/core/crypto"
	"frieren.vpn/core/engine"
	"frieren.vpn/core/geo"
	"frieren.vpn/core/parser"
	"frieren.vpn/core/ping"
	"frieren.vpn/core/subscription"
	"frieren.vpn/core/sysproxy"
	"frieren.vpn/core/types"
	xraycore "github.com/xtls/xray-core/core"
)

const CoreVersion = "1.0.0"

type rpcRequest struct {
	JSONRPC string          `json:"jsonrpc"`
	ID      any             `json:"id"`
	Method  string          `json:"method"`
	Params  json.RawMessage `json:"params"`
}

type rpcError struct {
	Code    int    `json:"code"`
	Message string `json:"message"`
}

type rpcResponse struct {
	JSONRPC string    `json:"jsonrpc"`
	ID      any       `json:"id,omitempty"`
	Result  any       `json:"result,omitempty"`
	Error   *rpcError `json:"error,omitempty"`
}

type rpcNotification struct {
	JSONRPC string `json:"jsonrpc"`
	Method  string `json:"method"`
	Params  any    `json:"params"`
}

// Server exposes Engine and utility methods over JSON-RPC 2.0 NDJSON connections
// (Named Pipe on Windows, Unix socket on Linux/macOS).
type Server struct {
	eng        *engine.Engine
	mu         sync.Mutex
	clients    map[*clientConn]struct{}
	shutdownFn func()
}

type clientConn struct {
	conn net.Conn
	mu   sync.Mutex
}

func (c *clientConn) writeJSON(v any) error {
	b, err := json.Marshal(v)
	if err != nil {
		return err
	}
	c.mu.Lock()
	defer c.mu.Unlock()
	_, err = c.conn.Write(append(b, '\n'))
	return err
}

// NewServer creates an IPC Server bound to an Engine.
func NewServer(eng *engine.Engine) *Server {
	return &Server{
		eng:     eng,
		clients: make(map[*clientConn]struct{}),
	}
}

// SetEngine binds an Engine instance after Server construction.
func (s *Server) SetEngine(eng *engine.Engine) {
	s.eng = eng
}

// SetShutdownFunc registers a callback invoked on core.shutdown RPC.
func (s *Server) SetShutdownFunc(fn func()) {
	s.shutdownFn = fn
}

// OnState implements engine.Callbacks.
func (s *Server) OnState(status types.VpnStatus) {
	s.broadcast("event.vpn_state", status)
}

// OnStats implements engine.Callbacks.
func (s *Server) OnStats(st types.TrafficStats) {
	s.broadcast("event.traffic_stats", st)
}

// OnLog implements engine.Callbacks.
func (s *Server) OnLog(entry types.LogEntry) {
	s.broadcast("event.log_line", entry)
}

// OnDownloadProgress implements engine.ProgressCallbacks.
func (s *Server) OnDownloadProgress(p types.DownloadProgress) {
	s.broadcast("event.download_progress", p)
}

func (s *Server) broadcast(method string, params any) {
	msg := rpcNotification{
		JSONRPC: "2.0",
		Method:  method,
		Params:  params,
	}
	s.mu.Lock()
	conns := make([]*clientConn, 0, len(s.clients))
	for c := range s.clients {
		conns = append(conns, c)
	}
	s.mu.Unlock()

	for _, c := range conns {
		_ = c.writeJSON(msg)
	}
}

// Serve accepts connections on ln until ctx is cancelled.
func (s *Server) Serve(ctx context.Context, ln net.Listener) error {
	go func() {
		<-ctx.Done()
		_ = ln.Close()
	}()

	for {
		conn, err := ln.Accept()
		if err != nil {
			if ctx.Err() != nil {
				return nil
			}
			return err
		}
		cc := &clientConn{conn: conn}
		s.mu.Lock()
		s.clients[cc] = struct{}{}
		s.mu.Unlock()

		go s.handleClient(ctx, cc)
	}
}

func (s *Server) handleClient(ctx context.Context, cc *clientConn) {
	defer func() {
		s.mu.Lock()
		delete(s.clients, cc)
		s.mu.Unlock()
		_ = cc.conn.Close()
	}()

	var wg sync.WaitGroup
	defer wg.Wait()

	scanner := bufio.NewScanner(cc.conn)
	scanner.Buffer(make([]byte, 64*1024), 16*1024*1024)
	for scanner.Scan() {
		line := scanner.Bytes()
		if len(line) == 0 {
			continue
		}
		var req rpcRequest
		if err := json.Unmarshal(line, &req); err != nil {
			_ = cc.writeJSON(rpcResponse{
				JSONRPC: "2.0",
				Error:   &rpcError{Code: -32700, Message: "invalid JSON"},
			})
			continue
		}
		wg.Add(1)
		go func(r rpcRequest) {
			defer wg.Done()
			resp := s.dispatch(ctx, r)
			_ = cc.writeJSON(resp)
			if r.Method == "core.shutdown" && s.shutdownFn != nil {
				s.shutdownFn()
			}
		}(req)
	}
	if err := scanner.Err(); err != nil && err != io.EOF {
		s.eng.AppendLog("warn", "ipc", err.Error())
	}
}

func (s *Server) dispatch(ctx context.Context, req rpcRequest) rpcResponse {
	ok := func(res any) rpcResponse {
		return rpcResponse{JSONRPC: "2.0", ID: req.ID, Result: res}
	}
	fail := func(code int, msg string) rpcResponse {
		return rpcResponse{JSONRPC: "2.0", ID: req.ID, Error: &rpcError{Code: code, Message: msg}}
	}

	switch req.Method {
	case "core.shutdown":
		if s.eng != nil {
			_ = s.eng.Stop()
		}
		_ = sysproxy.DisableIfLocal()
		return ok(map[string]bool{"ok": true})

	case "core.version":
		geoDir := ""
		if s.eng != nil {
			geoDir = s.eng.GeoDir()
		}
		ipOk, siteOk, ipSz, siteSz := geo.Status(geoDir)
		tunVer := "tun2socks v2.7.0"
		switch runtime.GOOS {
		case "windows":
			tunVer = "tun2socks v2.7.0; Wintun"
		case "linux":
			tunVer = "tun2socks v2.7.0; Linux TUN"
		case "darwin":
			tunVer = "tun2socks v2.7.0; macOS utun"
		}
		return ok(types.CoreVersionInfo{
			Version:       CoreVersion,
			XrayVersion:   xraycore.Version(),
			TunVersion:    tunVer,
			OsInfo:        runtime.GOOS + " " + runtime.GOARCH,
			GeoDir:        geoDir,
			GeoIPExists:   ipOk,
			GeoSiteExists: siteOk,
			GeoIPSize:     ipSz,
			GeoSiteSize:   siteSz,
		})

	case "geo.status":
		var p struct {
			TargetDir  string `json:"target_dir"`
			GeositeURL string `json:"geosite_url"`
			GeoipURL   string `json:"geoip_url"`
		}
		_ = json.Unmarshal(req.Params, &p)
		dir := p.TargetDir
		if dir == "" && s.eng != nil {
			dir = s.eng.GeoDir()
		}
		ipOk, siteOk, ipSz, siteSz := geo.Status(dir)
		return ok(map[string]any{
			"geo_dir":        dir,
			"geoip_exists":   ipOk,
			"geosite_exists": siteOk,
			"geoip_size":     ipSz,
			"geosite_size":   siteSz,
			"needs_update":   geo.NeedsUpdate(dir, p.GeositeURL, p.GeoipURL),
		})

	case "vpn.status":
		return ok(s.eng.Status())

	case "vpn.detect_conflicts":
		st := s.eng.Status()
		active := st.State == types.StateConnected || st.State == types.StateConnecting
		return ok(sysproxy.DetectConflicts(active))

	case "vpn.resolve_conflicts":
		_ = s.eng.Stop()
		if err := sysproxy.ResolveConflicts(); err != nil {
			return fail(-32004, err.Error())
		}
		return ok(sysproxy.DetectConflicts(false))

	case "vpn.start":
		var p types.StartRequest
		if err := json.Unmarshal(req.Params, &p); err != nil {
			return fail(-32602, err.Error())
		}
		if err := s.eng.Start(p); err != nil {
			return fail(-32000, err.Error())
		}
		return ok(s.eng.Status())

	case "vpn.stop":
		if err := s.eng.Stop(); err != nil {
			return fail(-32000, err.Error())
		}
		return ok(s.eng.Status())

	case "vpn.restart":
		var p types.StartRequest
		if err := json.Unmarshal(req.Params, &p); err != nil {
			return fail(-32602, err.Error())
		}
		if err := s.eng.Restart(p); err != nil {
			return fail(-32000, err.Error())
		}
		return ok(s.eng.Status())

	case "logs.recent":
		return ok(s.eng.RecentLogs())

	case "import.parse":
		var p types.ParseRequest
		if err := json.Unmarshal(req.Params, &p); err != nil {
			return fail(-32602, err.Error())
		}
		return ok(parser.ParseInput(p.RawInput, p.LocalHWID))

	case "subscription.fetch":
		var p types.FetchSubscriptionRequest
		if err := json.Unmarshal(req.Params, &p); err != nil {
			return fail(-32602, err.Error())
		}
		res, err := subscription.FetchWithProgress(ctx, p, s.OnDownloadProgress)
		if err != nil {
			return fail(-32001, err.Error())
		}
		return ok(res)

	case "ping.batch":
		var p types.PingBatchRequest
		if err := json.Unmarshal(req.Params, &p); err != nil {
			return fail(-32602, err.Error())
		}
		if p.DirectInterface == "" && s.eng != nil {
			st := s.eng.Status()
			isAnyTun := st.TunnelMode == types.TunnelModeTun ||
				st.TunnelMode == types.TunnelModeXrayTun ||
				st.TunnelMode == types.TunnelModeSingBox
			if st.State == types.StateConnected && isAnyTun {
				if physIf := s.eng.ActiveOutboundInterface(); physIf != "" {
					p.DirectInterface = physIf
				}
			}
		}
		if res, okWorker := runPingSubprocess(ctx, p, func(ev types.PingResultEvent) {
			s.broadcast("event.ping_result", ev)
		}); okWorker {
			return ok(res)
		}
		if ctx.Err() != nil {
			return fail(-32002, "ping cancelled")
		}
		return ok(ping.BatchWithProgress(ctx, p, func(nodeID int64, ms, done, total int) {
			s.broadcast("event.ping_result", types.PingResultEvent{
				Task:      "ping_result",
				NodeID:    nodeID,
				Ms:        ms,
				DoneCount: done,
				Total:     total,
			})
		}))

	case "geo.update":
		var p struct {
			GeositeURL string `json:"geosite_url"`
			GeoipURL   string `json:"geoip_url"`
			TargetDir  string `json:"target_dir"`
		}
		if err := json.Unmarshal(req.Params, &p); err != nil {
			return fail(-32602, err.Error())
		}
		if p.TargetDir == "" && s.eng != nil {
			p.TargetDir = s.eng.GeoDir()
		}
		if err := geo.UpdateWithProgress(ctx, p.GeositeURL, p.GeoipURL, p.TargetDir, s.OnDownloadProgress); err != nil {
			return fail(-32002, err.Error())
		}
		return ok(map[string]bool{"updated": true})

	case "crypto.decrypt_frieren":
		var p struct {
			CipherURI string `json:"cipher_uri"`
			LocalHWID string `json:"local_hwid"`
		}
		if err := json.Unmarshal(req.Params, &p); err != nil {
			return fail(-32602, err.Error())
		}
		plain, err := crypto.DecryptLink(p.CipherURI, p.LocalHWID)
		if err != nil {
			return fail(-32003, err.Error())
		}
		return ok(map[string]string{"plain": plain})

	default:
		return fail(-32601, "method not found: "+req.Method)
	}
}

func runPingSubprocess(
	ctx context.Context,
	req types.PingBatchRequest,
	onResult func(types.PingResultEvent),
) (types.PingBatchResult, bool) {
	exe, err := os.Executable()
	if err != nil || exe == "" {
		return types.PingBatchResult{}, false
	}
	payload, err := json.Marshal(req)
	if err != nil {
		return types.PingBatchResult{}, false
	}
	cmd := exec.CommandContext(ctx, exe, "-ping", "-ping-stream")
	configureSubprocessCmd(cmd)
	cmd.Stdin = bytes.NewReader(payload)
	stdoutPipe, err := cmd.StdoutPipe()
	if err != nil {
		return types.PingBatchResult{}, false
	}
	if err := cmd.Start(); err != nil {
		return types.PingBatchResult{}, false
	}

	var finalRes types.PingBatchResult
	hasFinal := false
	scanner := bufio.NewScanner(stdoutPipe)
	scanner.Buffer(make([]byte, 64*1024), 4*1024*1024)
	for scanner.Scan() {
		line := bytes.TrimSpace(scanner.Bytes())
		if !bytes.HasPrefix(line, []byte{'{'}) {
			continue
		}
		var packet struct {
			Type   string                 `json:"type"`
			Event  *types.PingResultEvent `json:"event"`
			Result *types.PingBatchResult `json:"result"`
		}
		if json.Unmarshal(line, &packet) != nil {
			continue
		}
		if packet.Type == "result" && packet.Event != nil {
			if onResult != nil {
				onResult(*packet.Event)
			}
		} else if packet.Type == "done" && packet.Result != nil {
			finalRes = *packet.Result
			hasFinal = true
		}
	}
	if err := cmd.Wait(); err != nil && !hasFinal {
		return types.PingBatchResult{}, false
	}
	if !hasFinal {
		return types.PingBatchResult{}, false
	}
	return finalRes, true
}
