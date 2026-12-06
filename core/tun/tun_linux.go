//go:build linux && !android

package tun

import (
	"fmt"
	"net"
	"os/exec"
	"strings"
	"sync"
	"time"

	"frieren.vpn/core/types"
)

const linuxTunCIDR = "172.29.0.1/30"

var (
	linuxMu           sync.Mutex
	linuxBypassRoutes []string
	linuxTunIf        string
)

func detectOutboundInterface() string {
	_, ifName, err := detectLinuxDefaultRoute()
	if err != nil {
		return ""
	}
	return ifName
}

func configurePlatformTun(ifName string, cfg types.StartRequest, onLog func(level, source, msg string)) error {
	logf := func(level, format string, args ...any) {
		if onLog != nil {
			onLog(level, "tun", fmt.Sprintf(format, args...))
		}
	}

	gw, physIf, gwErr := detectLinuxDefaultRoute()
	if gwErr != nil {
		logf("warn", "Не найден физический default route на Linux: %v", gwErr)
	} else {
		logf("info", "Физический шлюз Linux: %s (dev=%s)", gw, physIf)
	}

	if _, err := waitForLinuxTun(ifName, 1800*time.Millisecond); err != nil {
		return err
	}

	_ = exec.Command("ip", "addr", "replace", linuxTunCIDR, "dev", ifName).Run()
	mtu := cfg.Tun.MTU
	if mtu <= 0 {
		mtu = 1500
	}
	if out, err := exec.Command("ip", "link", "set", "dev", ifName, "mtu", fmt.Sprintf("%d", mtu), "up").CombinedOutput(); err != nil {
		return fmt.Errorf("ip link set up %s: %v (%s)", ifName, err, strings.TrimSpace(string(out)))
	}

	linuxMu.Lock()
	linuxTunIf = ifName
	linuxBypassRoutes = nil
	if gw != "" {
		for _, ip := range collectBypassTargets(cfg) {
			args := []string{"route", "replace", ip + "/32", "via", gw}
			if physIf != "" {
				args = append(args, "dev", physIf)
			}
			if out, err := exec.Command("ip", args...).CombinedOutput(); err == nil {
				linuxBypassRoutes = append(linuxBypassRoutes, ip+"/32")
			} else {
				logf("warn", "Linux bypass route %s пропущен: %v (%s)", ip, err, strings.TrimSpace(string(out)))
			}
		}
	}
	linuxMu.Unlock()

	for _, half := range []string{"0.0.0.0/1", "128.0.0.0/1"} {
		if out, err := exec.Command("ip", "route", "replace", half, "dev", ifName, "metric", "5").CombinedOutput(); err != nil {
			cleanupPlatformTun(ifName)
			return fmt.Errorf("ip route add %s: %v (%s)", half, err, strings.TrimSpace(string(out)))
		}
	}

	logf("info", "Linux TUN маршруты применены (%s, cidr=%s)", ifName, linuxTunCIDR)
	return nil
}

func cleanupPlatformTun(ifName string) {
	linuxMu.Lock()
	activeIf := linuxTunIf
	if activeIf == "" {
		activeIf = ifName
	}
	routes := append([]string(nil), linuxBypassRoutes...)
	linuxBypassRoutes = nil
	linuxTunIf = ""
	linuxMu.Unlock()

	if activeIf != "" {
		for _, half := range []string{"0.0.0.0/1", "128.0.0.0/1"} {
			_ = exec.Command("ip", "route", "del", half, "dev", activeIf).Run()
		}
		_ = exec.Command("ip", "link", "set", "dev", activeIf, "down").Run()
	}
	for _, r := range routes {
		_ = exec.Command("ip", "route", "del", r).Run()
	}
}

func cleanupStalePlatformTun() {
	cleanupPlatformTun("frieren0")
}

func waitForLinuxTun(ifName string, timeout time.Duration) (*net.Interface, error) {
	deadline := time.Now().Add(timeout)
	for {
		if inf, err := net.InterfaceByName(ifName); err == nil {
			return inf, nil
		}
		if time.Now().After(deadline) {
			return nil, fmt.Errorf("Linux TUN интерфейс %q не создан (проверьте права CAP_NET_ADMIN / sudo)", ifName)
		}
		time.Sleep(100 * time.Millisecond)
	}
}

func detectLinuxDefaultRoute() (gw string, ifName string, err error) {
	out, err := exec.Command("ip", "-4", "route", "show", "default").CombinedOutput()
	if err != nil {
		return "", "", err
	}
	for _, line := range strings.Split(string(out), "\n") {
		fields := strings.Fields(line)
		var g, dev string
		for i := 0; i < len(fields)-1; i++ {
			if fields[i] == "via" {
				g = fields[i+1]
			} else if fields[i] == "dev" {
				dev = fields[i+1]
			}
		}
		if g != "" && dev != "" && !strings.Contains(dev, "frieren") && !strings.Contains(dev, "tun") {
			return g, dev, nil
		}
	}
	return "", "", fmt.Errorf("default IPv4 gateway not found")
}
