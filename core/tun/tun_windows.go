//go:build windows

package tun

import (
	"encoding/json"
	"fmt"
	"net"
	"os/exec"
	"regexp"
	"strconv"
	"strings"
	"sync"
	"time"

	"frieren.vpn/core/types"
)

const (
	tunLocalIP = "172.29.0.1"
	tunMask    = "255.255.255.252"
	tunGateway = "172.29.0.2"
)

var (
	bypassMu     sync.Mutex
	bypassRoutes []string
	activeTunIdx string
)

func detectOutboundInterface() string {
	_, ifName, _, err := detectDefaultGateway()
	if err != nil {
		return ""
	}
	return ifName
}

// configurePlatformTun assigns IPv4 address, DNS, host bypass routes for the VPN server & DNS,
// and split default routes (0.0.0.0/1 + 128.0.0.0/1) to the WinTUN interface.
func configurePlatformTun(ifName string, cfg types.StartRequest, onLog func(level, source, msg string)) error {
	logf := func(level, format string, args ...any) {
		if onLog != nil {
			onLog(level, "tun", fmt.Sprintf(format, args...))
		}
	}

	// Capture physical default gateway BEFORE adding TUN routes to avoid routing loops.
	gw, physIfName, physIdx, gwErr := detectDefaultGateway()
	if gwErr != nil {
		logf("warn", "Не найден физический шлюз по умолчанию: %v", gwErr)
	} else {
		logf("info", "Физический шлюз: %s (интерфейс: %s, idx=%s)", gw, physIfName, physIdx)
	}

	// Wait until WinTUN actually creates and registers the adapter.
	tunIf, err := waitForAdapter(ifName, 1800*time.Millisecond)
	if err != nil {
		return err
	}
	tunIdx := strconv.Itoa(tunIf.Index)

	serverIPs := resolveOutboundIPs(cfg.OutboundJSON)
	bypassTargets := append([]string{}, serverIPs...)
	for _, dnsCandidate := range []string{cfg.DNS.RemoteIP, cfg.DNS.DomesticIP, "1.1.1.1", "1.0.0.1", "8.8.8.8", "77.88.8.8"} {
		if ip := net.ParseIP(strings.TrimSpace(dnsCandidate)); ip != nil && ip.To4() != nil {
			bypassTargets = append(bypassTargets, ip.String())
		}
	}

	bypassMu.Lock()
	bypassRoutes = nil
	activeTunIdx = tunIdx
	if gw != "" {
		seen := make(map[string]struct{}, len(bypassTargets))
		for _, ip := range bypassTargets {
			if _, dup := seen[ip]; dup {
				continue
			}
			seen[ip] = struct{}{}
			args := []string{"add", ip, "mask", "255.255.255.255", gw, "metric", "1"}
			if physIdx != "" {
				args = append(args, "IF", physIdx)
			}
			if out, err := exec.Command("route", args...).CombinedOutput(); err == nil {
				bypassRoutes = append(bypassRoutes, ip)
			} else {
				logf("warn", "Bypass route для %s пропущен: %v (%s)", ip, err, strings.TrimSpace(string(out)))
			}
		}
	}
	bypassMu.Unlock()

	ipCmd := exec.Command("netsh", "interface", "ipv4", "set", "address",
		"name="+ifName, "source=static", "addr="+tunLocalIP, "mask="+tunMask)
	if out, err := ipCmd.CombinedOutput(); err != nil {
		cleanupPlatformTun(ifName)
		return fmt.Errorf("netsh set address: %v (%s)", err, strings.TrimSpace(string(out)))
	}

	dnsIP := strings.TrimSpace(cfg.DNS.RemoteIP)
	if dnsIP == "" {
		dnsIP = "1.1.1.1"
	}
	dnsCmd := exec.Command("netsh", "interface", "ipv4", "set", "dnsservers",
		"name="+ifName, "source=static", "address="+dnsIP, "validate=no")
	if out, err := dnsCmd.CombinedOutput(); err != nil {
		logf("warn", "netsh set dnsservers (%s): %v (%s)", dnsIP, err, strings.TrimSpace(string(out)))
	}

	if cfg.Tun.MTU > 0 {
		_ = exec.Command("netsh", "interface", "ipv4", "set", "subinterface",
			ifName, fmt.Sprintf("mtu=%d", cfg.Tun.MTU), "store=active").Run()
	}

	// Route all traffic into WinTUN with low metric via two /1 halves using exact numeric interface index.
	halves := []struct {
		prefix string
		dest   string
	}{
		{"0.0.0.0/1", "0.0.0.0"},
		{"128.0.0.0/1", "128.0.0.0"},
	}
	for _, h := range halves {
		routeCmd := exec.Command("route", "add", h.dest, "mask", "128.0.0.0", tunGateway, "metric", "5", "IF", tunIdx)
		if out, err := routeCmd.CombinedOutput(); err != nil {
			// Fallback to netsh syntax if route.exe fails
			nCmd := exec.Command("netsh", "interface", "ipv4", "add", "route",
				"prefix="+h.prefix, "interface="+ifName, "nexthop="+tunGateway, "metric=5")
			if out2, err2 := nCmd.CombinedOutput(); err2 != nil {
				cleanupPlatformTun(ifName)
				return fmt.Errorf("add TUN route %s failed: route(%v: %s) / netsh(%v: %s)",
					h.prefix, err, strings.TrimSpace(string(out)), err2, strings.TrimSpace(string(out2)))
			}
		}
	}

	logf("info", "TUN маршруты применены (%s idx=%s, ip=%s/30, dns=%s)", ifName, tunIdx, tunLocalIP, dnsIP)
	return nil
}

func waitForAdapter(ifName string, timeout time.Duration) (*net.Interface, error) {
	deadline := time.Now().Add(timeout)
	for {
		if inf, err := net.InterfaceByName(ifName); err == nil {
			return inf, nil
		}
		if time.Now().After(deadline) {
			return nil, fmt.Errorf("TUN-адаптер %q не создан (запустите приложение от имени Администратора и проверьте wintun.dll)", ifName)
		}
		time.Sleep(100 * time.Millisecond)
	}
}

func cleanupPlatformTun(ifName string) {
	bypassMu.Lock()
	tunIdx := activeTunIdx
	activeTunIdx = ""
	routes := append([]string(nil), bypassRoutes...)
	bypassRoutes = nil
	bypassMu.Unlock()

	if tunIdx != "" {
		_ = exec.Command("route", "delete", "0.0.0.0", "mask", "128.0.0.0", tunGateway, "IF", tunIdx).Run()
		_ = exec.Command("route", "delete", "128.0.0.0", "mask", "128.0.0.0", tunGateway, "IF", tunIdx).Run()
	}
	if ifName != "" {
		for _, prefix := range []string{"0.0.0.0/1", "128.0.0.0/1"} {
			_ = exec.Command("netsh", "interface", "ipv4", "delete", "route",
				prefix, ifName, tunGateway).Run()
		}
	}
	for _, ip := range routes {
		_ = exec.Command("route", "delete", ip).Run()
	}
}

func resolveOutboundIPs(raw json.RawMessage) []string {
	var ob map[string]any
	if err := json.Unmarshal(raw, &ob); err != nil {
		return nil
	}
	settings, _ := ob["settings"].(map[string]any)
	if settings == nil {
		return nil
	}
	var host string
	for _, key := range []string{"vnext", "servers"} {
		if arr, ok := settings[key].([]any); ok && len(arr) > 0 {
			if m, ok := arr[0].(map[string]any); ok {
				host, _ = m["address"].(string)
				break
			}
		}
	}
	if host == "" {
		host, _ = settings["address"].(string)
	}
	if host == "" {
		return nil
	}
	if ip := net.ParseIP(host); ip != nil && ip.To4() != nil {
		return []string{ip.String()}
	}
	ips, err := net.LookupIP(host)
	if err != nil {
		return nil
	}
	var out []string
	for _, ip := range ips {
		if v4 := ip.To4(); v4 != nil {
			out = append(out, v4.String())
		}
	}
	return out
}

func detectDefaultGateway() (gw string, ifName string, ifIdx string, err error) {
	out, err := exec.Command("route", "print", "-4", "0.0.0.0").CombinedOutput()
	if err != nil {
		return "", "", "", err
	}
	re := regexp.MustCompile(`0\.0\.0\.0\s+0\.0\.0\.0\s+(\d+\.\d+\.\d+\.\d+)\s+(\d+\.\d+\.\d+\.\d+)\s+\d+`)
	matches := re.FindAllStringSubmatch(string(out), -1)
	if len(matches) == 0 {
		return "", "", "", fmt.Errorf("default IPv4 gateway not found")
	}

	ifaces, _ := net.Interfaces()
	for _, m := range matches {
		candGW := m[1]
		candLocalIP := m[2]
		if strings.HasPrefix(candLocalIP, "172.19.") || strings.HasPrefix(candLocalIP, "172.29.") {
			continue
		}
		for _, inf := range ifaces {
			lowerName := strings.ToLower(inf.Name)
			if strings.Contains(lowerName, "frieren") || strings.Contains(lowerName, "wintun") || strings.Contains(lowerName, "happ") {
				continue
			}
			addrs, _ := inf.Addrs()
			for _, a := range addrs {
				ipNet, ok := a.(*net.IPNet)
				if !ok || ipNet.IP == nil {
					continue
				}
				if ipNet.IP.String() == candLocalIP {
					return candGW, inf.Name, strconv.Itoa(inf.Index), nil
				}
			}
		}
		return candGW, "", "", nil
	}
	return matches[0][1], "", "", nil
}
