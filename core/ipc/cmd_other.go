//go:build !windows

package ipc

import "os/exec"

func configureSubprocessCmd(cmd *exec.Cmd) {}
