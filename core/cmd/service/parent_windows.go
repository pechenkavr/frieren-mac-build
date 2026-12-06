//go:build windows

package main

import (
	"context"
	"time"

	"golang.org/x/sys/windows"
)

func watchParentProcess(ctx context.Context, pid int, onExit func()) {
	if pid <= 0 {
		return
	}
	handle, err := windows.OpenProcess(windows.PROCESS_QUERY_LIMITED_INFORMATION|windows.SYNCHRONIZE, false, uint32(pid))
	if err != nil {
		// Parent already exited before we attached.
		if onExit != nil {
			onExit()
		}
		return
	}
	defer windows.CloseHandle(handle)

	ticker := time.NewTicker(600 * time.Millisecond)
	defer ticker.Stop()

	for {
		select {
		case <-ctx.Done():
			return
		case <-ticker.C:
			ev, err := windows.WaitForSingleObject(handle, 0)
			if err != nil || ev == windows.WAIT_OBJECT_0 {
				if onExit != nil {
					onExit()
				}
				return
			}
		}
	}
}
