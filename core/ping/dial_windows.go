//go:build windows

package ping

import (
	"encoding/binary"
	"net"
	"syscall"
	"time"
	"unsafe"
)

const ipUnicastIf = 31

// SetSocketProtector is a no-op on Windows (bypass uses DirectInterface instead).
func SetSocketProtector(fn func(fd uintptr)) {}

func currentProtector() func(fd uintptr) { return nil }

func newDirectDialer(timeout time.Duration, directIf string) net.Dialer {
	d := net.Dialer{Timeout: timeout}
	if directIf == "" {
		return d
	}
	inf, err := net.InterfaceByName(directIf)
	if err != nil {
		return d
	}
	var bytes [4]byte
	binary.BigEndian.PutUint32(bytes[:], uint32(inf.Index))
	ifVal := int(*(*uint32)(unsafe.Pointer(&bytes[0])))
	d.Control = func(network, address string, c syscall.RawConn) error {
		return c.Control(func(fd uintptr) {
			_ = syscall.SetsockoptInt(syscall.Handle(fd), syscall.IPPROTO_IP, ipUnicastIf, ifVal)
		})
	}
	return d
}
