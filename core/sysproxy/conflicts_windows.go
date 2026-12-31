//go:build windows

package sysproxy

import (
	"encoding/csv"
	"net"
	"os/exec"
	"strconv"
	"strings"
	"sync/atomic"
	"syscall"
	"time"

	"frieren.vpn/core/types"
	"golang.org/x/sys/windows/registry"
)

var ownSingBoxPID atomic.Int64

// SetOwnSingBoxPID registers FrierenVPN's own bundled sing-box.exe PID so conflict
// detection never flags or kills our own engine process.
func SetOwnSingBoxPID(pid int) {
	ownSingBoxPID.Store(int64(pid))
}

var knownVpnIfHints = []string{
	"happ",
	"nekoray",
	"nekobox",
	"v2ray",
	"sing-box",
	"singbox",
	"clash",
	"mihomo",
	"amnezia",
	"wireguard",
	"hiddify",
	"outline",
	"openvpn",
	"tap-windows",
	"wintun",
	"mullvad",
	"protonvpn",
}

var knownVpnProcs = map[string]string{
	"happ.exe":         "Happ",
	"xray.exe":         "Xray",
	"sing-box.exe":     "sing-box",
	"v2ray.exe":        "V2Ray",
	"v2rayn.exe":       "v2rayN",
	"nekobox.exe":      "NekoBox",
	"nekobox_core.exe": "NekoBox Core",
	"nekoray.exe":      "NekoRay",
	"mihomo.exe":       "Mihomo",
	"clash-verge.exe":  "Clash Verge",
	"hiddify.exe":      "Hiddify",
	"amneziavpn.exe":   "AmneziaVPN",
	"wireguard.exe":    "WireGuard",
	"openvpn.exe":      "OpenVPN",
}

// DetectConflicts inspects active Windows network adapters, running VPN client processes,
// and active system proxy settings (excluding FrierenVPN's own FrierenTUN).
func DetectConflicts(frierenActive bool) types.ConflictReport {
	var rep types.ConflictReport

	if ifaces, err := net.Interfaces(); err == nil {
		for _, inf := range ifaces {
			if inf.Flags&net.FlagUp == 0 {
				continue
			}
			lower := strings.ToLower(inf.Name)
			if strings.Contains(lower, "frieren") {
				continue
			}
			for _, hint := range knownVpnIfHints {
				if strings.Contains(lower, hint) {
					rep.Interfaces = append(rep.Interfaces, inf.Name)
					break
				}
			}
		}
	}

	taskCmd := exec.Command("tasklist", "/FO", "CSV", "/NH")
	taskCmd.SysProcAttr = &syscall.SysProcAttr{HideWindow: true, CreationFlags: 0x08000000}
	if out, err := taskCmd.Output(); err == nil {
		r := csv.NewReader(strings.NewReader(string(out)))
		rows, _ := r.ReadAll()
		seenProc := map[string]struct{}{}
		ownPID := ownSingBoxPID.Load()
		for _, row := range rows {
			if len(row) == 0 {
				continue
			}
			img := strings.TrimSpace(row[0])
			lower := strings.ToLower(img)
			if lower == "sing-box.exe" && ownPID > 0 && len(row) > 1 {
				if pid, err := strconv.ParseInt(strings.TrimSpace(row[1]), 10, 64); err == nil && pid == ownPID {
					continue
				}
			}
			if _, match := knownVpnProcs[lower]; match {
				if _, dup := seenProc[lower]; !dup {
					seenProc[lower] = struct{}{}
					rep.Processes = append(rep.Processes, img)
				}
			}
		}
	}

	if !frierenActive {
		if k, err := registry.OpenKey(registry.CURRENT_USER, internetSettingsKey, registry.QUERY_VALUE); err == nil {
			enabled, _, errEn := k.GetIntegerValue("ProxyEnable")
			srv, _, errSrv := k.GetStringValue("ProxyServer")
			_ = k.Close()
			trimmed := strings.TrimSpace(srv)
			if errEn == nil && enabled == 1 && errSrv == nil && trimmed != "" {
				// Ignore FrierenVPN's own leftover local proxy ports (10808/10809) — clean them instead of warning.
				if trimmed == "127.0.0.1:10809" || trimmed == "127.0.0.1:10808" {
					_ = Disable()
				} else {
					rep.ProxyServer = trimmed
				}
			}
		}
	}

	var parts []string
	if len(rep.Interfaces) > 0 {
		parts = append(parts, "Адаптеры: "+strings.Join(rep.Interfaces, ", "))
	}
	if len(rep.Processes) > 0 {
		parts = append(parts, "Процессы: "+strings.Join(rep.Processes, ", "))
	}
	if rep.ProxyServer != "" {
		parts = append(parts, "Системный прокси: "+rep.ProxyServer)
	}
	if len(parts) > 0 {
		rep.HasConflict = true
		rep.Summary = strings.Join(parts, " • ")
	}
	return rep
}

// ResolveConflicts stops conflicting known VPN client processes and clears any external Windows system proxy.
func ResolveConflicts() error {
	rep := DetectConflicts(false)
	for _, proc := range rep.Processes {
		killCmd := exec.Command("taskkill", "/F", "/IM", proc, "/T")
		killCmd.SysProcAttr = &syscall.SysProcAttr{HideWindow: true, CreationFlags: 0x08000000}
		_ = killCmd.Run()
	}
	if rep.ProxyServer != "" {
		_ = Disable()
	}
	if len(rep.Processes) > 0 || len(rep.Interfaces) > 0 {
		deadline := time.Now().Add(2 * time.Second)
		for time.Now().Before(deadline) {
			next := DetectConflicts(false)
			if len(next.Interfaces) == 0 && len(next.Processes) == 0 {
				break
			}
			time.Sleep(150 * time.Millisecond)
		}
	}
	return nil
}
