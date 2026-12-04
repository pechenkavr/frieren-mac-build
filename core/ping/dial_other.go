//go:build !windows

package ping

import (
	"net"
	"time"
)

func newDirectDialer(timeout time.Duration, directIf string) net.Dialer {
	return net.Dialer{Timeout: timeout}
}
