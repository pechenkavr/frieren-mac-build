//go:build windows

package tun

import wun "golang.zx2c4.com/wireguard/tun"

func init() {
	wun.WintunTunnelType = "FrierenVPN"
}
