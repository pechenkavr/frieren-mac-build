package singbox

import (
	"bufio"
	"context"
	"encoding/json"
	"fmt"
	"io"
	"net"
	"net/http"
	"os"
	"os/exec"
	"path/filepath"
	"regexp"
	"runtime"
	"strings"
	"sync"
	"time"

	"frieren.vpn/core/types"
)

// FindBinary locates the bundled sing-box executable next to frieren-service or in PATH.
func FindBinary() (string, error) {
	binName := "sing-box"
	if runtime.GOOS == "windows" {
		binName = "sing-box.exe"
	}

	var candidates []string
	if exe, err := os.Executable(); err == nil {
		dir := filepath.Dir(exe)
		candidates = append(candidates,
			filepath.Join(dir, binName),
			filepath.Join(dir, "core", binName),
			filepath.Join(dir, "..", "core", binName),
		)
	}
	if wd, err := os.Getwd(); err == nil {
		candidates = append(candidates,
			filepath.Join(wd, binName),
			filepath.Join(wd, "core", "build", binName),
		)
	}

	for _, c := range candidates {
		if st, err := os.Stat(c); err == nil && !st.IsDir() {
			return c, nil
		}
	}
	if p, err := exec.LookPath(binName); err == nil {
		return p, nil
	}
	return "", fmt.Errorf("бинарник %s не найден рядом с приложением — переустановите FrierenVPN App или выберите режим TUN / Xray TUN", binName)
}

// Runner manages an external sing-box subprocess, graceful route teardown, log streaming, and Clash API stats.
type Runner struct {
	mu       sync.Mutex
	cmd      *exec.Cmd
	cfgPath  string
	cancel   context.CancelFunc
	done     chan struct{}
	stopping bool
	lastErr  string
	rxTotal  int64
	txTotal  int64
	logFn    func(level, source, msg string)
	statsFn  func(st types.TrafficStats)
}

// PID returns the OS process ID of the running sing-box subprocess (0 if stopped).
func (r *Runner) PID() int {
	if r == nil {
		return 0
	}
	r.mu.Lock()
	defer r.mu.Unlock()
	if r.cmd != nil && r.cmd.Process != nil {
		return r.cmd.Process.Pid
	}
	return 0
}

// Start launches sing-box with the provided JSON config and waits until the local mixed port is ready.
// If the process exits unexpectedly after startup, onExit is called with the last error message.
func Start(
	ctx context.Context,
	cfgBytes []byte,
	mixedPort int,
	clashPort int,
	logFn func(level, source, msg string),
	statsFn func(st types.TrafficStats),
	onExit func(errMsg string),
) (*Runner, error) {
	binPath, err := FindBinary()
	if err != nil {
		return nil, err
	}

	tmpDir := os.TempDir()
	cfgPath := filepath.Join(tmpDir, fmt.Sprintf("frieren-singbox-%d.json", time.Now().UnixNano()))
	if err := os.WriteFile(cfgPath, cfgBytes, 0o600); err != nil {
		return nil, fmt.Errorf("не удалось записать конфиг sing-box: %w", err)
	}

	// Use plain exec.Command (NOT CommandContext) so Stop() can send a graceful signal
	// allowing sing-box to remove auto_route/strict_route routes and DNS before exit.
	runCtx, cancel := context.WithCancel(context.Background())
	cmd := exec.Command(binPath, "run", "-c", cfgPath)
	hideWindow(cmd)

	stdout, err := cmd.StdoutPipe()
	if err != nil {
		cancel()
		_ = os.Remove(cfgPath)
		return nil, err
	}
	stderr, err := cmd.StderrPipe()
	if err != nil {
		cancel()
		_ = os.Remove(cfgPath)
		return nil, err
	}

	if err := cmd.Start(); err != nil {
		cancel()
		_ = os.Remove(cfgPath)
		return nil, fmt.Errorf("не удалось запустить sing-box: %w", err)
	}

	r := &Runner{
		cmd:     cmd,
		cfgPath: cfgPath,
		cancel:  cancel,
		done:    make(chan struct{}),
		logFn:   logFn,
		statsFn: statsFn,
	}

	startedCh := make(chan struct{})
	go r.readPipe(stdout)
	go r.readPipe(stderr)
	go func() {
		waitErr := cmd.Wait()
		close(r.done)
		// If sing-box exited unexpectedly after startup, notify Engine
		select {
		case <-startedCh:
			r.mu.Lock()
			wasStopping := r.stopping
			msg := r.lastErr
			r.mu.Unlock()
			if !wasStopping && onExit != nil {
				if msg == "" && waitErr != nil {
					msg = waitErr.Error()
				}
				if msg == "" {
					msg = "процесс sing-box неожиданно завершился"
				}
				onExit(msg)
			}
		default:
		}
	}()

	// Wait for mixed-in port to become ready or early exit
	readyAddr := fmt.Sprintf("127.0.0.1:%d", mixedPort)
	deadline := time.NewTimer(6 * time.Second)
	defer deadline.Stop()
	ticker := time.NewTicker(120 * time.Millisecond)
	defer ticker.Stop()

	for {
		select {
		case <-ctx.Done():
			_ = r.Stop()
			return nil, ctx.Err()
		case <-r.done:
			r.mu.Lock()
			msg := r.lastErr
			r.mu.Unlock()
			_ = os.Remove(cfgPath)
			if msg == "" {
				msg = "sing-box завершился сразу после запуска (возможно, нужны права администратора для TUN)"
			}
			return nil, fmt.Errorf("sing-box error: %s", msg)
		case <-deadline.C:
			r.mu.Lock()
			msg := r.lastErr
			r.mu.Unlock()
			_ = r.Stop()
			if msg == "" {
				msg = fmt.Sprintf("таймаут запуска sing-box (порт 127.0.0.1:%d не открылся)", mixedPort)
			}
			return nil, fmt.Errorf("sing-box error: %s", msg)
		case <-ticker.C:
			conn, dialErr := net.DialTimeout("tcp", readyAddr, 150*time.Millisecond)
			if dialErr == nil {
				_ = conn.Close()
				close(startedCh)
				if clashPort > 0 && statsFn != nil {
					go r.trafficLoop(runCtx, clashPort)
				}
				return r, nil
			}
		}
	}
}

var ansiEscapeRe = regexp.MustCompile(`\x1b\[[0-9;]*[a-zA-Z]`)

func (r *Runner) readPipe(pipe io.Reader) {
	sc := bufio.NewScanner(pipe)
	buf := make([]byte, 0, 16*1024)
	sc.Buffer(buf, 256*1024)
	for sc.Scan() {
		line := strings.TrimSpace(ansiEscapeRe.ReplaceAllString(sc.Text(), ""))
		if line == "" {
			continue
		}
		lower := strings.ToLower(line)
		level := "info"
		if strings.Contains(lower, "fatal") || strings.Contains(lower, "error") {
			level = "error"
			r.mu.Lock()
			r.lastErr = line
			r.mu.Unlock()
		} else if strings.Contains(lower, "warn") {
			level = "warn"
		}
		if r.logFn != nil {
			r.logFn(level, "sing-box", line)
		}
	}
}

func (r *Runner) trafficLoop(ctx context.Context, clashPort int) {
	endpoint := fmt.Sprintf("http://127.0.0.1:%d/traffic", clashPort)
	client := &http.Client{}

	for {
		if ctx.Err() != nil {
			return
		}
		req, err := http.NewRequestWithContext(ctx, http.MethodGet, endpoint, nil)
		if err != nil {
			return
		}
		resp, err := client.Do(req)
		if err != nil {
			select {
			case <-ctx.Done():
				return
			case <-time.After(2 * time.Second):
				continue
			}
		}
		sc := bufio.NewScanner(resp.Body)
		for sc.Scan() {
			var frame struct {
				Up   int64 `json:"up"`
				Down int64 `json:"down"`
			}
			if json.Unmarshal(sc.Bytes(), &frame) == nil {
				r.txTotal += frame.Up
				r.rxTotal += frame.Down
				if r.statsFn != nil {
					r.statsFn(types.TrafficStats{
						RxBps:   frame.Down,
						TxBps:   frame.Up,
						RxTotal: r.rxTotal,
						TxTotal: r.txTotal,
					})
				}
			}
		}
		_ = resp.Body.Close()
		select {
		case <-ctx.Done():
			return
		case <-time.After(1 * time.Second):
		}
	}
}

// Stop gracefully signals sing-box to tear down TUN/routes/DNS, falling back to Kill on timeout.
func (r *Runner) Stop() error {
	if r == nil {
		return nil
	}
	r.mu.Lock()
	r.stopping = true
	cancel := r.cancel
	cfgPath := r.cfgPath
	done := r.done
	cmd := r.cmd
	r.cancel = nil
	r.cfgPath = ""
	r.mu.Unlock()

	if cancel != nil {
		cancel()
	}
	if cmd != nil && cmd.Process != nil {
		_ = signalGracefulStop(cmd.Process)
		if done != nil {
			select {
			case <-done:
			case <-time.After(2500 * time.Millisecond):
				_ = cmd.Process.Kill()
				select {
				case <-done:
				case <-time.After(1 * time.Second):
				}
			}
		}
	}
	if cfgPath != "" {
		_ = os.Remove(cfgPath)
	}
	return nil
}

// PickFreePort finds an available local TCP port (preferring preferred if non-zero and free).
func PickFreePort(preferred int) int {
	if preferred > 0 {
		if ln, err := net.Listen("tcp", fmt.Sprintf("127.0.0.1:%d", preferred)); err == nil {
			_ = ln.Close()
			return preferred
		}
	}
	if ln, err := net.Listen("tcp", "127.0.0.1:0"); err == nil {
		defer ln.Close()
		if addr, ok := ln.Addr().(*net.TCPAddr); ok {
			return addr.Port
		}
	}
	if preferred > 0 {
		return preferred
	}
	return 10809
}
