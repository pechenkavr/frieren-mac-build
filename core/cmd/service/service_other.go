//go:build !windows

package main

func isWindowsService() bool {
	return false
}

func runWindowsService(pipePath, geoDir string) error {
	return nil
}
