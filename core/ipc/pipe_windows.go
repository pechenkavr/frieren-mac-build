//go:build windows

package ipc

import "net"

const DefaultPipePath = "127.0.0.1:47912"

// Listen opens a local loopback TCP listener so non-elevated UI clients
// can communicate cleanly with an elevated Windows Service without pipe ACL or overlapped-I/O deadlocks.
func Listen(addr string) (net.Listener, error) {
	if addr == "" || addr == `\\.\pipe\frieren_vpn_core` {
		addr = DefaultPipePath
	}
	return net.Listen("tcp", addr)
}
