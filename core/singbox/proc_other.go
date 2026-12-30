//go:build !windows

package singbox

import "os/exec"

func hideWindow(_ *exec.Cmd) {}
