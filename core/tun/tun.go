package tun

import (
	"encoding/json"
	"fmt"
	"runtime"
	"strings"
	"sync"

	"frieren.vpn/core/types"
)

// hysteriaDesktopTunMTU keeps IPv4 UDP payloads <= 1112 bytes (1140 - 20 IP - 8 UDP),
// well below Xray Hysteria2's 1200-byte MaxDatagramFrameSize minus UDP header (~1160 bytes).
// This prevents Hysteria2 UDP fragmentation and avoids Xray's 1-slot Defragger dropping
// interleaved Discord screen-share / WebRTC video packets.
const hysteriaDesktopTunMTU = 1140

func isHysteriaOutbound(raw json.RawMessage) bool {
	if len(raw) == 0 {
		return false
	}
	var head struct {
		Protocol string `json:"protocol"`
	}
	if err := json.Unmarshal(raw, &head); err != nil {
		return false
	}
	p := strings.ToLower(strings.TrimSpace(head.Protocol))
	return p == "hysteria" || p == "hysteria2"
}

// Bridge wires an OS TUN device (Android tunFd or Windows WinTUN adapter)
// into Xray's local SOCKS5 inbound via tun2socks v2.
type Bridge struct {
	mu      sync.Mutex
	running bool
	ifName  string
	t2sInst *t2sInstance
	onLog   func(level, source, msg string)
}

// CleanupStalePlatformTun removes leftover TUN routes from previous unclean exits.
func CleanupStalePlatformTun() {
	cleanupStalePlatformTun()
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
	if cfg.Tun.FD <= 0 && isHysteriaOutbound(cfg.OutboundJSON) && mtu > hysteriaDesktopTunMTU {
		mtu = hysteriaDesktopTunMTU
		cfg.Tun.MTU = mtu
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

	inst, err := startTun2Socks(ifName, cfg.Tun.FD, mtu, socksPort)
	if err != nil {
		return fmt.Errorf("start tun2socks: %w", err)
	}

	if cfg.Tun.FD <= 0 {
		if err := configurePlatformTun(ifName, cfg, b.onLog); err != nil {
			inst.Close()
			return fmt.Errorf("configure platform TUN: %w", err)
		}
	}

	b.ifName = ifName
	b.t2sInst = inst
	b.running = true
	if b.onLog != nil {
		device := fmt.Sprintf("tun://%s", ifName)
		if cfg.Tun.FD > 0 {
			device = fmt.Sprintf("fd://%d", cfg.Tun.FD)
		}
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
	if !b.running && b.t2sInst == nil {
		return
	}
	cleanupPlatformTun(b.ifName)
	if b.t2sInst != nil {
		b.t2sInst.Close()
		b.t2sInst = nil
	}
	b.running = false
	if b.onLog != nil {
		b.onLog("info", "tun", "tun2socks остановлен")
	}
}
