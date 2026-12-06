//go:build android

package tun

import "frieren.vpn/core/types"

func detectOutboundInterface() string {
	return ""
}

func configurePlatformTun(ifName string, cfg types.StartRequest, onLog func(level, source, msg string)) error {
	// Android VpnService configures TUN IP/DNS/routes before passing tunFd.
	return nil
}

func cleanupPlatformTun(ifName string) {}

func cleanupStalePlatformTun() {}
