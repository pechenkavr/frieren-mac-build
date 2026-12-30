package tun

import (
	"fmt"
	"os"
	"runtime"
	"strconv"
	"time"

	t2s_core "github.com/xjasonlyu/tun2socks/v2/core"
	"github.com/xjasonlyu/tun2socks/v2/core/adapter"
	"github.com/xjasonlyu/tun2socks/v2/core/device"
	"github.com/xjasonlyu/tun2socks/v2/core/device/fdbased"
	t2s_tun "github.com/xjasonlyu/tun2socks/v2/core/device/tun"
	"github.com/xjasonlyu/tun2socks/v2/core/option"
	"github.com/xjasonlyu/tun2socks/v2/dialer"
	t2s_log "github.com/xjasonlyu/tun2socks/v2/log"
	"github.com/xjasonlyu/tun2socks/v2/proxy/socks5"
	"github.com/xjasonlyu/tun2socks/v2/tunnel"
	"gvisor.dev/gvisor/pkg/tcpip/adapters/gonet"
	"gvisor.dev/gvisor/pkg/tcpip/stack"
	"gvisor.dev/gvisor/pkg/tcpip/transport/udp"
	"gvisor.dev/gvisor/pkg/waiter"
)

type t2sInstance struct {
	dev device.Device
	stk *stack.Stack
}

// startTun2Socks safely initializes tun2socks without calling log.Fatalf (which would os.Exit the core process).
func startTun2Socks(ifName string, tunFD int, mtu int, socksPort int) (*t2sInstance, error) {
	t2s_log.SetLogger(t2s_log.Must(t2s_log.NewLeveled(t2s_log.ErrorLevel)))
	dialer.Reset()

	pxy, err := socks5.New(fmt.Sprintf("127.0.0.1:%d", socksPort), "", "")
	if err != nil {
		return nil, fmt.Errorf("create socks5 proxy: %w", err)
	}
	tunnel.T().SetProxy(pxy)
	tunnel.T().SetUDPTimeout(120 * time.Second)

	var dev device.Device
	if tunFD > 0 {
		// Clamp mobile TUN fd MTU to 1280 to match Android VpnService.Builder.setMtu(1280),
		// preventing dropped >1280B packets and stalled Telegram media downloads.
		if mtu <= 0 || mtu > 1280 {
			mtu = 1280
		}
		offset := 0
		if runtime.GOOS == "ios" {
			offset = 4
		}
		dev, err = fdbased.Open(strconv.Itoa(tunFD), uint32(mtu), offset)
		if err != nil {
			_ = os.NewFile(uintptr(tunFD), "tun").Close()
			return nil, fmt.Errorf("open tun fd %d: %w", tunFD, err)
		}
	} else {
		dev, err = t2s_tun.Open(ifName, uint32(mtu))
		if err != nil {
			return nil, fmt.Errorf("open tun %q: %w", ifName, err)
		}
	}

	maxBuf := 2 * 1024 * 1024
	if runtime.GOOS == "android" || runtime.GOOS == "ios" {
		maxBuf = 1024 * 1024
	}
	opts := []option.Option{
		option.WithTCPModerateReceiveBuffer(true),
		option.WithTCPSACKEnabled(true),
		option.WithTCPDelay(false),
		option.WithTCPSendBufferSizeRange(4*1024, 256*1024, maxBuf),
		option.WithTCPReceiveBufferSizeRange(4*1024, 256*1024, maxBuf),
	}
	stk, err := t2s_core.CreateStack(&t2s_core.Config{
		LinkEndpoint:     dev,
		TransportHandler: tunnel.T(),
		Options:          opts,
	})
	if err != nil {
		dev.Close()
		return nil, fmt.Errorf("create tun2socks stack: %w", err)
	}
	// Replace tun2socks's default UDP forwarder (which leaves gVisor at 32 KiB UDP
	// receive/send buffers) with a 1 MiB buffer forwarder for high-bitrate Discord/WebRTC video.
	installLargeBufferUDPForwarder(stk, tunnel.T(), int64(maxBuf/2))

	return &t2sInstance{dev: dev, stk: stk}, nil
}

type largeBufUDPConn struct {
	*gonet.UDPConn
	id stack.TransportEndpointID
}

func (c *largeBufUDPConn) ID() stack.TransportEndpointID {
	return c.id
}

func installLargeBufferUDPForwarder(s *stack.Stack, h adapter.TransportHandler, bufBytes int64) {
	if bufBytes < 256*1024 {
		bufBytes = 256 * 1024
	}
	f := udp.NewForwarder(s, func(r *udp.ForwarderRequest) bool {
		var (
			wq waiter.Queue
			id = r.ID()
		)
		ep, err := r.CreateEndpoint(&wq)
		if err != nil {
			return false
		}
		ep.SocketOptions().SetReceiveBufferSize(bufBytes, false)
		ep.SocketOptions().SetSendBufferSize(bufBytes, false)
		h.HandleUDP(&largeBufUDPConn{
			UDPConn: gonet.NewUDPConn(&wq, ep),
			id:      id,
		})
		return true
	})
	s.SetTransportProtocolHandler(udp.ProtocolNumber, f.HandlePacket)
}

func (inst *t2sInstance) Close() {
	if inst == nil {
		return
	}
	if inst.dev != nil {
		inst.dev.Close()
		inst.dev = nil
	}
	if inst.stk != nil {
		inst.stk.Close()
		inst.stk.Wait()
		inst.stk = nil
	}
}
