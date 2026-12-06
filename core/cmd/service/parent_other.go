//go:build !windows

package main

import (
	"context"
	"syscall"
	"time"
)

func watchParentProcess(ctx context.Context, pid int, onExit func()) {
	if pid <= 0 {
		return
	}
	ticker := time.NewTicker(700 * time.Millisecond)
	defer ticker.Stop()

	for {
		select {
		case <-ctx.Done():
			return
		case <-ticker.C:
			if err := syscall.Kill(pid, 0); err != nil {
				if onExit != nil {
					onExit()
				}
				return
			}
		}
	}
}
