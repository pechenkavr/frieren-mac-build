//go:build linux && !android

package sysproxy

import (
	"fmt"
	"os/exec"
)

// Enable configures GNOME system proxy settings if gsettings is available.
func Enable(httpPort int) error {
	if _, err := exec.LookPath("gsettings"); err != nil {
		return nil
	}
	portStr := fmt.Sprintf("%d", httpPort)
	cmds := [][]string{
		{"set", "org.gnome.system.proxy", "mode", "manual"},
		{"set", "org.gnome.system.proxy.http", "host", "127.0.0.1"},
		{"set", "org.gnome.system.proxy.http", "port", portStr},
		{"set", "org.gnome.system.proxy.https", "host", "127.0.0.1"},
		{"set", "org.gnome.system.proxy.https", "port", portStr},
	}
	for _, args := range cmds {
		_ = exec.Command("gsettings", args...).Run()
	}
	return nil
}

// Disable restores GNOME proxy mode to none.
func Disable() error {
	if _, err := exec.LookPath("gsettings"); err != nil {
		return nil
	}
	return exec.Command("gsettings", "set", "org.gnome.system.proxy", "mode", "none").Run()
}

// DisableIfLocal restores GNOME proxy mode to none.
func DisableIfLocal() error {
	return Disable()
}
