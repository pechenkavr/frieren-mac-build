//go:build android

package sysproxy

// Enable is a no-op on Android (VpnService captures traffic via TUN).
func Enable(httpPort int) error {
	return nil
}

// Disable is a no-op on Android.
func Disable() error {
	return nil
}

// DisableIfLocal is a no-op on Android.
func DisableIfLocal() error {
	return nil
}
