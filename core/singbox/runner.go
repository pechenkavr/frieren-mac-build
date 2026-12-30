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

// Runner manages an external sing-box subprocess, log streaming, and Clash API traffic polling.
type Runner struct {
	mu       sync.Mutex
	cmd      *exec.Cmd
	cfgPath  string
	cancel   context.CancelFunc
	done     chan struct{}
	lastErr  string
	rxTotal  int64
	txTotal  int64
	logFn    func(level, source, msg string)
	statsFn  func(st types.TrafficStats)
}

// Start launches sing-box with the provided JSON config and waits until the local mixed port is ready.
func Start(
	ctx context.Context,
	cfgBytes []byte,
	mixedPort int,
	clashPort int,
	logFn func(level, source, msg string),
	statsFn func(st types.TrafficStats),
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

	runCtx, cancel := context.WithCancel(context.Background())
	cmd := exec.CommandContext(runCtx, binPath, "run", "-c", cfgPath)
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

	go r.readPipe(stdout)
	go r.readPipe(stderr)
	go func() {
		_ = cmd.Wait()
		close(r.done)
	}()

	// Wait for mixed-in port to become ready or early exit
	readyAddr := fmt.Sprintf("127.0.0.1:%d", mixedPort)
	deadline := time.NewTimer(5 * time.Second)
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
			// Even if TCP probe didn't catch it yet, if process is still alive assume started
			goto started
		case <-ticker.C:
			conn, dialErr := net.DialTimeout("tcp", readyAddr, 150*time.Millisecond)
			if dialErr == nil {
				_ = conn.Close()
				goto started
			}
		}
	}

started:
	if clashPort > 0 && statsFn != nil {
		go r.trafficLoop(runCtx, clashPort)
	}
	return r, nil
}

func (r *Runner) readPipe(pipe io.Reader) {
	sc := bufio.NewScanner(pipe)
	buf := make([]byte, 0, 16*1024)
	sc.Buffer(buf, 256*1024)
	for sc.Scan() {
		line := strings.TrimSpace(sc.Text())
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

// Stop terminates the sing-box subprocess and cleans up its temporary config file.
func (r *Runner) Stop() error {
	if r == nil {
		return nil
	}
	r.mu.Lock()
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
		_ = cmd.Process.Kill()
	}
	if done != nil {
		select {
		case <-done:
		case <-time.After(2 * time.Second):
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
