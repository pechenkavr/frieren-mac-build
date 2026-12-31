//go:build windows

package singbox

import (
	"os"
	"os/exec"
	"syscall"
)

var (
	kernel32DLL              = syscall.NewLazyDLL("kernel32.dll")
	procGenerateConsoleCtrl  = kernel32DLL.NewProc("GenerateConsoleCtrlEvent")
)

func hideWindow(cmd *exec.Cmd) {
	cmd.SysProcAttr = &syscall.SysProcAttr{
		HideWindow: true,
		// CREATE_NO_WINDOW | CREATE_NEW_PROCESS_GROUP so CTRL_BREAK_EVENT triggers graceful route/DNS teardown
		CreationFlags: 0x08000000 | syscall.CREATE_NEW_PROCESS_GROUP,
	}
}

func signalGracefulStop(p *os.Process) error {
	if p == nil {
		return nil
	}
	r1, _, err := procGenerateConsoleCtrl.Call(uintptr(syscall.CTRL_BREAK_EVENT), uintptr(p.Pid))
	if r1 == 0 {
		return err
	}
	return nil
}
