//go:build windows

package tun

import (
	"encoding/json"
	"fmt"
	"net"
	"os"
	"os/exec"
	"path/filepath"
	"regexp"
	"sort"
	"strconv"
	"strings"
	"sync"
	"syscall"
	"time"

	"frieren.vpn/core/types"
)

const (
	tunLocalIP = "172.29.0.1"
	tunMask    = "255.255.255.252"
	tunGateway = "172.29.0.2"
	tunIPv6    = "fdfe:dcba:9876::1"

	xrayTunLocalIP = "172.29.1.1"
	xrayTunGateway = "172.29.1.2"
	xrayTunIPv6    = "fdfe:dcba:9878::1"
)

func tunSubnetsForInterface(ifName string) (localIP, gateway, ipv6 string) {
	if strings.EqualFold(strings.TrimSpace(ifName), "FrierenXrayTUN") {
		return xrayTunLocalIP, xrayTunGateway, xrayTunIPv6
	}
	return tunLocalIP, tunGateway, tunIPv6
}

func interfaceHasIP(ifName, wantIP string) bool {
	inf, err := net.InterfaceByName(ifName)
	if err != nil {
		return false
	}
	addrs, err := inf.Addrs()
	if err != nil {
		return false
	}
	for _, a := range addrs {
		if ipNet, ok := a.(*net.IPNet); ok && ipNet.IP != nil && ipNet.IP.String() == wantIP {
			return true
		}
	}
	return false
}

var (
	bypassMu     sync.Mutex
	bypassRoutes []string
	activeTunIdx string
)

type persistedRoutes struct {
	IfName string   `json:"if_name"`
	TunIdx string   `json:"tun_idx"`
	Bypass []string `json:"bypass"`
}

func routesStateFilePath() string {
	return filepath.Join(os.TempDir(), "frieren_vpn_active_routes.json")
}

func hiddenCmd(name string, args ...string) *exec.Cmd {
	cmd := exec.Command(name, args...)
	cmd.SysProcAttr = &syscall.SysProcAttr{
		HideWindow:    true,
		CreationFlags: 0x08000000, // CREATE_NO_WINDOW
	}
	return cmd
}

func detectOutboundInterface() string {
	_, ifName, _, err := detectDefaultGateway()
	if err != nil {
		return ""
	}
	return ifName
}

func isVirtualOrVpnIfName(name string) bool {
	lower := strings.ToLower(name)
	for _, hint := range []string{
		"frieren", "wintun", "happ", "amnezia", "wireguard", "openvpn",
		"tap-", "radmin", "hamachi", "vmware", "virtualbox", "vbox",
		"hyper-v", "vethernet", "wsl", "docker", "loopback",
	} {
		if strings.Contains(lower, hint) {
			return true
		}
	}
	return false
}

// configurePlatformTun assigns IPv4 address, internal TUN DNS, host bypass routes for the VPN server,
// and split default routes (0.0.0.0/1 + 128.0.0.0/1) to the WinTUN interface.
func configurePlatformTun(ifName string, cfg types.StartRequest, onLog func(level, source, msg string)) error {
	logf := func(level, format string, args ...any) {
		if onLog != nil {
			onLog(level, "tun", fmt.Sprintf(format, args...))
		}
	}

	// Always clear any leftover routes from a prior unclean exit before reading the physical gateway.
	cleanupStalePlatformTun()

	// Capture physical default gateway BEFORE adding TUN routes to avoid routing loops.
	gw, physIfName, physIdx, gwErr := detectDefaultGateway()
	if gwErr != nil {
		logf("warn", "Не найден физический шлюз по умолчанию: %v", gwErr)
	} else {
		logf("info", "Физический шлюз: %s (интерфейс: %s, idx=%s)", gw, physIfName, physIdx)
	}

	// Wait until WinTUN actually creates and registers the adapter.
	tunIf, err := waitForAdapter(ifName, 4*time.Second)
	if err != nil {
		return err
	}
	tunIdx := strconv.Itoa(tunIf.Index)

	bypassTargets := collectBypassTargets(cfg)

	bypassMu.Lock()
	bypassRoutes = nil
	activeTunIdx = tunIdx
	if gw != "" {
		for _, ip := range bypassTargets {
			_ = hiddenCmd("route", "delete", ip).Run()
			args := []string{"add", ip, "mask", "255.255.255.255", gw, "metric", "1"}
			if physIdx != "" {
				args = append(args, "IF", physIdx)
			}
			if out, err := hiddenCmd("route", args...).CombinedOutput(); err == nil {
				bypassRoutes = append(bypassRoutes, ip)
			} else {
				logf("warn", "Bypass route для %s пропущен: %v (%s)", ip, err, strings.TrimSpace(string(out)))
			}
		}
	}
	savePersistedRoutesLocked(ifName, tunIdx, bypassRoutes)
	bypassMu.Unlock()

	localIP, gwIP, v6IP := tunSubnetsForInterface(ifName)

	// Clear any stale IPv4 address on this adapter before assigning static IP (prevents netsh "The object already exists").
	_ = hiddenCmd("netsh", "interface", "ipv4", "delete", "address", "name="+ifName, "addr="+localIP, "store=active").Run()
	_ = hiddenCmd("netsh", "interface", "ipv4", "delete", "address", "name="+ifName, "addr="+localIP).Run()

	if out, err := hiddenCmd("netsh", "interface", "ipv4", "set", "address",
		"name="+ifName, "source=static", "addr="+localIP, "mask="+tunMask, "store=active").CombinedOutput(); err != nil {
		// Retry without store=active on older Windows builds, unless the IP is already bound to this interface.
		if !interfaceHasIP(ifName, localIP) {
			if out2, err2 := hiddenCmd("netsh", "interface", "ipv4", "set", "address",
				"name="+ifName, "source=static", "addr="+localIP, "mask="+tunMask).CombinedOutput(); err2 != nil && !interfaceHasIP(ifName, localIP) {
				cleanupPlatformTun(ifName)
				return fmt.Errorf("netsh set address: %v (%s / %s)", err2, strings.TrimSpace(string(out)), strings.TrimSpace(string(out2)))
			}
		}
	}

	// Point Windows system DNS inside the TUN subnet so all DNS queries hit tun2socks -> Xray dns-out / FakeDNS.
	if out, err := hiddenCmd("netsh", "interface", "ipv4", "set", "dnsservers",
		"name="+ifName, "source=static", "address="+gwIP, "validate=no").CombinedOutput(); err != nil {
		logf("warn", "netsh set dnsservers (%s): %v (%s)", gwIP, err, strings.TrimSpace(string(out)))
	}

	if cfg.Tun.MTU > 0 {
		_ = hiddenCmd("netsh", "interface", "ipv4", "set", "subinterface",
			ifName, fmt.Sprintf("mtu=%d", cfg.Tun.MTU), "store=active").Run()
	}

	// Route all IPv4 traffic into WinTUN via two /1 halves using exact numeric interface index.
	halves := []struct {
		prefix string
		dest   string
	}{
		{"0.0.0.0/1", "0.0.0.0"},
		{"128.0.0.0/1", "128.0.0.0"},
	}
	for _, h := range halves {
		_ = hiddenCmd("route", "delete", h.dest, "mask", "128.0.0.0", gwIP).Run()
		routeCmd := hiddenCmd("route", "add", h.dest, "mask", "128.0.0.0", gwIP, "metric", "5", "IF", tunIdx)
		if out, err := routeCmd.CombinedOutput(); err != nil {
			nCmd := hiddenCmd("netsh", "interface", "ipv4", "add", "route",
				"prefix="+h.prefix, "interface="+ifName, "nexthop="+gwIP, "metric=5", "store=active")
			if out2, err2 := nCmd.CombinedOutput(); err2 != nil {
				cleanupPlatformTun(ifName)
				return fmt.Errorf("add TUN route %s failed: route(%v: %s) / netsh(%v: %s)",
					h.prefix, err, strings.TrimSpace(string(out)), err2, strings.TrimSpace(string(out2)))
			}
		}
	}

	_ = hiddenCmd("ipconfig", "/flushdns").Run()

	// Capture IPv6 default routes inside WinTUN (preventing ChatGPT/game IPv6 leaks on Russian ISPs).
	_ = hiddenCmd("netsh", "interface", "ipv6", "delete", "address",
		"interface="+ifName, "address="+v6IP, "store=active").Run()
	_ = hiddenCmd("netsh", "interface", "ipv6", "add", "address",
		"interface="+ifName, "address="+v6IP+"/126", "store=active").Run()
	_ = hiddenCmd("netsh", "interface", "ipv6", "add", "route",
		"prefix=::/1", "interface="+ifName, "metric=5", "store=active").Run()
	_ = hiddenCmd("netsh", "interface", "ipv6", "add", "route",
		"prefix=8000::/1", "interface="+ifName, "metric=5", "store=active").Run()

	logf("info", "TUN маршруты применены (%s idx=%s, ip=%s/30, dns=%s, ipv6=protected)", ifName, tunIdx, localIP, gwIP)
	return nil
}

func savePersistedRoutesLocked(ifName, tunIdx string, bypass []string) {
	data, err := json.Marshal(persistedRoutes{
		IfName: ifName,
		TunIdx: tunIdx,
		Bypass: bypass,
	})
	if err == nil {
		_ = os.WriteFile(routesStateFilePath(), data, 0o600)
	}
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
		time.Sleep(80 * time.Millisecond)
	}
}

func cleanupPlatformTun(ifName string) {
	bypassMu.Lock()
	tunIdx := activeTunIdx
	activeTunIdx = ""
	routes := append([]string(nil), bypassRoutes...)
	bypassRoutes = nil
	bypassMu.Unlock()

	deleteTunRoutes(ifName, tunIdx, routes)
	_ = os.Remove(routesStateFilePath())
	_ = hiddenCmd("ipconfig", "/flushdns").Run()
}

func cleanupStalePlatformTun() {
	var st persistedRoutes
	if raw, err := os.ReadFile(routesStateFilePath()); err == nil {
		_ = json.Unmarshal(raw, &st)
	}
	deleteTunRoutes(st.IfName, st.TunIdx, st.Bypass)
	_ = os.Remove(routesStateFilePath())
}

func deleteTunRoutes(ifName, tunIdx string, bypass []string) {
	for _, gw := range []string{tunGateway, xrayTunGateway} {
		_ = hiddenCmd("route", "delete", "0.0.0.0", "mask", "128.0.0.0", gw).Run()
		_ = hiddenCmd("route", "delete", "128.0.0.0", "mask", "128.0.0.0", gw).Run()
		if tunIdx != "" {
			_ = hiddenCmd("route", "delete", "0.0.0.0", "mask", "128.0.0.0", gw, "IF", tunIdx).Run()
			_ = hiddenCmd("route", "delete", "128.0.0.0", "mask", "128.0.0.0", gw, "IF", tunIdx).Run()
		}
	}

	seen := map[string]bool{}
	for _, name := range []string{ifName, "FrierenTUN", "FrierenXrayTUN"} {
		name = strings.TrimSpace(name)
		if name == "" || seen[name] {
			continue
		}
		seen[name] = true
		localIP, gwIP, v6IP := tunSubnetsForInterface(name)
		for _, prefix := range []string{"0.0.0.0/1", "128.0.0.0/1"} {
			_ = hiddenCmd("netsh", "interface", "ipv4", "delete", "route",
				prefix, name, gwIP).Run()
		}
		for _, prefix := range []string{"::/1", "8000::/1"} {
			_ = hiddenCmd("netsh", "interface", "ipv6", "delete", "route",
				prefix, name).Run()
		}
		_ = hiddenCmd("netsh", "interface", "ipv4", "delete", "address",
			"name="+name, "addr="+localIP, "store=active").Run()
		_ = hiddenCmd("netsh", "interface", "ipv6", "delete", "address",
			"interface="+name, "address="+v6IP, "store=active").Run()
	}
	for _, ip := range bypass {
		_ = hiddenCmd("route", "delete", ip).Run()
	}
}

func detectDefaultGateway() (gw string, ifName string, ifIdx string, err error) {
	out, err := hiddenCmd("route", "print", "-4", "0.0.0.0").CombinedOutput()
	if err != nil {
		return "", "", "", err
	}
	re := regexp.MustCompile(`0\.0\.0\.0\s+0\.0\.0\.0\s+(\d+\.\d+\.\d+\.\d+)\s+(\d+\.\d+\.\d+\.\d+)\s+(\d+)`)
	matches := re.FindAllStringSubmatch(string(out), -1)
	if len(matches) == 0 {
		return "", "", "", fmt.Errorf("default IPv4 gateway not found")
	}

	type gwCandidate struct {
		gw      string
		localIP string
		metric  int
	}
	cands := make([]gwCandidate, 0, len(matches))
	for _, m := range matches {
		metric, _ := strconv.Atoi(m[3])
		if metric <= 0 {
			metric = 999999
		}
		cands = append(cands, gwCandidate{
			gw:      m[1],
			localIP: m[2],
			metric:  metric,
		})
	}
	sort.SliceStable(cands, func(i, j int) bool {
		return cands[i].metric < cands[j].metric
	})

	ifaces, _ := net.Interfaces()
	for _, c := range cands {
		if strings.HasPrefix(c.localIP, "172.19.") || strings.HasPrefix(c.localIP, "172.29.") || strings.HasPrefix(c.localIP, "172.30.") {
			continue
		}
		for _, inf := range ifaces {
			if inf.Flags&net.FlagUp == 0 || inf.Flags&net.FlagLoopback != 0 {
				continue
			}
			if isVirtualOrVpnIfName(inf.Name) {
				continue
			}
			addrs, _ := inf.Addrs()
			for _, a := range addrs {
				ipNet, ok := a.(*net.IPNet)
				if !ok || ipNet.IP == nil {
					continue
				}
				if ipNet.IP.String() == c.localIP {
					return c.gw, inf.Name, strconv.Itoa(inf.Index), nil
				}
			}
		}
	}

	for _, c := range cands {
		if !strings.HasPrefix(c.localIP, "172.19.") && !strings.HasPrefix(c.localIP, "172.29.") && !strings.HasPrefix(c.localIP, "172.30.") {
			return c.gw, "", "", nil
		}
	}
	return cands[0].gw, "", "", nil
}
