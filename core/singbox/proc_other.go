//go:build !windows

package singbox

import (
	"os"
	"os/exec"
	"syscall"
)

func hideWindow(_ *exec.Cmd) {}

func signalGracefulStop(p *os.Process) error {
	if p == nil {
		return nil
	}
	return p.Signal(syscall.SIGINT)
}
