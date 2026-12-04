//go:build !windows

package ipc

import (
	"net"
	"os"
)

const DefaultPipePath = "/tmp/frieren_vpn_core.sock"

// Listen opens a Unix domain socket listener on Linux/macOS.
func Listen(path string) (net.Listener, error) {
	if path == "" {
		path = DefaultPipePath
	}
	_ = os.Remove(path)
	return net.Listen("unix", path)
}
