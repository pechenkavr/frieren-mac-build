//go:build windows

package sysproxy

import (
	"fmt"
	"strings"
	"syscall"

	"golang.org/x/sys/windows/registry"
)

const internetSettingsKey = `Software\Microsoft\Windows\CurrentVersion\Internet Settings`

var (
	wininet            = syscall.NewLazyDLL("wininet.dll")
	internetSetOptionW = wininet.NewProc("InternetSetOptionW")
)

const (
	internetOptionSettingsChanged = 39
	internetOptionRefresh         = 37
)

// Enable configures Windows WinINet HTTP/HTTPS system proxy on 127.0.0.1:httpPort.
func Enable(httpPort int) error {
	key, _, err := registry.CreateKey(registry.CURRENT_USER, internetSettingsKey, registry.SET_VALUE)
	if err != nil {
		return fmt.Errorf("open registry: %w", err)
	}
	defer key.Close()

	server := fmt.Sprintf("127.0.0.1:%d", httpPort)
	if err := key.SetDWordValue("ProxyEnable", 1); err != nil {
		return err
	}
	if err := key.SetStringValue("ProxyServer", server); err != nil {
		return err
	}
	if err := key.SetStringValue("ProxyOverride", "localhost;127.*;10.*;172.16.*;172.17.*;172.18.*;172.19.*;172.20.*;172.21.*;172.22.*;172.23.*;172.24.*;172.25.*;172.26.*;172.27.*;172.28.*;172.29.*;172.30.*;172.31.*;192.168.*;<local>"); err != nil {
		return err
	}
	notifyWinINet()
	return nil
}

// Disable turns off Windows system proxy and notifies active browsers/apps.
func Disable() error {
	key, err := registry.OpenKey(registry.CURRENT_USER, internetSettingsKey, registry.SET_VALUE)
	if err != nil {
		return err
	}
	defer key.Close()

	if err := key.SetDWordValue("ProxyEnable", 0); err != nil {
		return err
	}
	notifyWinINet()
	return nil
}

// DisableIfLocal disables Windows system proxy only if it currently points to 127.0.0.1.
func DisableIfLocal() error {
	key, err := registry.OpenKey(registry.CURRENT_USER, internetSettingsKey, registry.QUERY_VALUE)
	if err != nil {
		return err
	}
	enabled, _, errEn := key.GetIntegerValue("ProxyEnable")
	srv, _, errSrv := key.GetStringValue("ProxyServer")
	_ = key.Close()
	if errEn == nil && enabled == 1 && errSrv == nil && strings.HasPrefix(strings.TrimSpace(srv), "127.0.0.1:") {
		return Disable()
	}
	return nil
}

func notifyWinINet() {
	_, _, _ = internetSetOptionW.Call(0, internetOptionSettingsChanged, 0, 0)
	_, _, _ = internetSetOptionW.Call(0, internetOptionRefresh, 0, 0)
}
