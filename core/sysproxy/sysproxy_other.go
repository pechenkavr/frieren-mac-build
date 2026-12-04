//go:build !windows

package sysproxy

// Enable is a no-op on Android (VpnService captures traffic via TUN).
func Enable(httpPort int) error {
	return nil
}

// Disable is a no-op on non-desktop platforms.
func Disable() error {
	return nil
}
