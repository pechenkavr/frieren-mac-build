package tun

import (
	"fmt"
	"runtime"
	"sync"

	"frieren.vpn/core/types"
	t2s "github.com/xjasonlyu/tun2socks/v2/engine"
)

// Bridge wires an OS TUN device (Android tunFd or Windows WinTUN adapter)
// into Xray's local SOCKS5 inbound via tun2socks v2.
type Bridge struct {
	mu       sync.Mutex
	running  bool
	ifName   string
	onLog    func(level, source, msg string)
}

// NewBridge constructs a TUN bridge with an optional logger.
func NewBridge(onLog func(level, source, msg string)) *Bridge {
	return &Bridge{onLog: onLog}
}

// DetectOutboundInterface returns the OS physical default interface name before TUN setup.
func (b *Bridge) DetectOutboundInterface() string {
	return detectOutboundInterface()
}

// Start launches tun2socks v2 against the configured FD (Android) or WinTUN adapter (Windows).
func (b *Bridge) Start(cfg types.StartRequest) error {
	b.mu.Lock()
	defer b.mu.Unlock()

	if b.running {
		b.stopLocked()
	}

	mtu := cfg.Tun.MTU
	if mtu <= 0 {
		mtu = 1500
	}
	socksPort := cfg.Advanced.SocksPort
	if socksPort <= 0 {
		socksPort = 10808
	}
	ifName := cfg.Tun.InterfaceName
	if ifName == "" {
		switch runtime.GOOS {
		case "darwin":
			ifName = "utun"
		case "linux":
			ifName = "frieren0"
		default:
			ifName = "FrierenTUN"
		}
	}

	device := fmt.Sprintf("tun://%s", ifName)
	if cfg.Tun.FD > 0 {
		device = fmt.Sprintf("fd://%d", cfg.Tun.FD)
	}

	key := &t2s.Key{
		Device:                   device,
		Proxy:                    fmt.Sprintf("socks5://127.0.0.1:%d", socksPort),
		MTU:                      mtu,
		LogLevel:                 "error",
		TCPModerateReceiveBuffer: true,
		TCPSendBufferSize:        "4MB",
		TCPReceiveBufferSize:     "4MB",
	}

	t2s.Insert(key)
	t2s.Start()

	if cfg.Tun.FD <= 0 {
		if err := configurePlatformTun(ifName, cfg, b.onLog); err != nil {
			t2s.Stop()
			return fmt.Errorf("configure platform TUN: %w", err)
		}
	}

	b.ifName = ifName
	b.running = true
	if b.onLog != nil {
		b.onLog("info", "tun", fmt.Sprintf("tun2socks запущен (device=%s, mtu=%d, socks=127.0.0.1:%d)",
			device, mtu, socksPort))
	}
	return nil
}

// Stop stops the tun2socks engine and cleans up OS routes if created.
func (b *Bridge) Stop() error {
	b.mu.Lock()
	defer b.mu.Unlock()
	b.stopLocked()
	return nil
}

func (b *Bridge) stopLocked() {
	if !b.running {
		return
	}
	cleanupPlatformTun(b.ifName)
	t2s.Stop()
	b.running = false
	if b.onLog != nil {
		b.onLog("info", "tun", "tun2socks остановлен")
	}
}
