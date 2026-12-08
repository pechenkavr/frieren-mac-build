package main

import (
	"context"
	"encoding/json"
	"flag"
	"log"
	"os"
	"os/signal"
	"sync"
	"syscall"
	"time"

	"frieren.vpn/core/engine"
	"frieren.vpn/core/ipc"
	"frieren.vpn/core/ping"
	"frieren.vpn/core/sysproxy"
	"frieren.vpn/core/tun"
	"frieren.vpn/core/types"
	xlog "github.com/xtls/xray-core/common/log"
)

type nopXrayLog struct{}

func (nopXrayLog) Handle(xlog.Message) {}

func main() {
	consoleMode := flag.Bool("console", false, "run in foreground console mode instead of OS service")
	pingWorker := flag.Bool("ping", false, "run isolated batch ping worker reading JSON from stdin")
	pingStream := flag.Bool("ping-stream", false, "stream NDJSON ping events before final summary line")
	pipePath := flag.String("pipe", ipc.DefaultPipePath, "IPC pipe/socket path")
	geoDir := flag.String("geodir", "", "path to directory containing geosite.dat and geoip.dat")
	parentPid := flag.Int("parent-pid", 0, "optional UI parent PID; daemon exits cleanly if parent dies")
	flag.Parse()

	if *pingWorker {
		realStdout := os.Stdout
		os.Stdout = os.Stderr
		log.SetOutput(os.Stderr)
		xlog.RegisterHandler(nopXrayLog{})

		var req types.PingBatchRequest
		if err := json.NewDecoder(os.Stdin).Decode(&req); err != nil {
			log.Fatalf("ping decode error: %v", err)
		}
		ctx, cancel := context.WithTimeout(context.Background(), 45*time.Second)
		defer cancel()
		var outMu sync.Mutex
		res := ping.BatchWithProgress(ctx, req, func(nodeID int64, ms, done, total int) {
			if !*pingStream {
				return
			}
			line, _ := json.Marshal(struct {
				Type  string                `json:"type"`
				Event types.PingResultEvent `json:"event"`
			}{
				Type: "result",
				Event: types.PingResultEvent{
					Task:      "ping_result",
					NodeID:    nodeID,
					Ms:        ms,
					DoneCount: done,
					Total:     total,
				},
			})
			outMu.Lock()
			_, _ = realStdout.Write(append(line, '\n'))
			outMu.Unlock()
		})
		if *pingStream {
			doneLine, _ := json.Marshal(struct {
				Type   string                `json:"type"`
				Result types.PingBatchResult `json:"result"`
			}{
				Type:   "done",
				Result: res,
			})
			outMu.Lock()
			_, _ = realStdout.Write(append(doneLine, '\n'))
			outMu.Unlock()
			return
		}
		if err := json.NewEncoder(realStdout).Encode(res); err != nil {
			log.Fatalf("ping encode error: %v", err)
		}
		return
	}

	if !*consoleMode && isWindowsService() {
		if err := runWindowsService(*pipePath, *geoDir); err != nil {
			log.Fatalf("service error: %v", err)
		}
		return
	}

	if err := runCoreDaemon(context.Background(), *pipePath, *geoDir, *parentPid); err != nil {
		log.Fatalf("daemon error: %v", err)
	}
}

func runCoreDaemon(parent context.Context, pipePath, geoDir string, parentPid int) error {
	ctx, stop := signal.NotifyContext(parent, os.Interrupt, syscall.SIGTERM)
	defer stop()

	// Clean any leftover TUN routes or local system proxy from an earlier unclean crash.
	tun.CleanupStalePlatformTun()
	_ = sysproxy.DisableIfLocal()

	var eng *engine.Engine
	bridge := tun.NewBridge(func(level, source, msg string) {
		if eng != nil {
			eng.AppendLog(level, source, msg)
		}
	})
	srv := ipc.NewServer(nil)
	eng = engine.New(srv, bridge)
	srv.SetEngine(eng)
	srv.SetShutdownFunc(stop)

	if geoDir != "" {
		eng.SetGeoDir(geoDir)
	}

	if parentPid > 0 {
		go watchParentProcess(ctx, parentPid, func() {
			log.Printf("Parent PID %d exited; cleaning up VPN core", parentPid)
			stop()
		})
	}

	ln, err := ipc.Listen(pipePath)
	if err != nil {
		return err
	}
	log.Printf("FrierenVPN core daemon listening on %s", pipePath)

	defer func() {
		_ = eng.Stop()
		tun.CleanupStalePlatformTun()
		_ = sysproxy.DisableIfLocal()
	}()

	return srv.Serve(ctx, ln)
}
