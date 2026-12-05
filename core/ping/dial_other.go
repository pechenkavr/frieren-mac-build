//go:build !windows

package ping

import (
	"net"
	"sync"
	"syscall"
	"time"
)

var (
	protectorMu sync.RWMutex
	protectorFn func(fd uintptr)
)

// SetSocketProtector registers a host callback (used on Android via VpnService.protect)
// so direct ping and DNS sockets bypass the active TUN interface.
func SetSocketProtector(fn func(fd uintptr)) {
	protectorMu.Lock()
	protectorFn = fn
	protectorMu.Unlock()
}

func currentProtector() func(fd uintptr) {
	protectorMu.RLock()
	fn := protectorFn
	protectorMu.RUnlock()
	return fn
}

func newDirectDialer(timeout time.Duration, directIf string) net.Dialer {
	d := net.Dialer{Timeout: timeout}
	if fn := currentProtector(); fn != nil {
		d.Control = func(network, address string, c syscall.RawConn) error {
			return c.Control(func(fd uintptr) {
				fn(fd)
			})
		}
	}
	return d
}
