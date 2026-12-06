//go:build darwin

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

const (
	darwinTunLocal   = "172.29.0.1"
	darwinTunGateway = "172.29.0.2"
)

var (
	darwinMu           sync.Mutex
	darwinBypassRoutes []string
	darwinActiveIf     string
)

func detectOutboundInterface() string {
	_, ifName, err := detectDarwinDefaultRoute()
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

	gw, physIf, gwErr := detectDarwinDefaultRoute()
	if gwErr != nil {
		logf("warn", "Не найден шлюз macOS: %v", gwErr)
	} else {
		logf("info", "Физический шлюз macOS: %s (interface=%s)", gw, physIf)
	}

	actualIf, err := waitForDarwinUtun(ifName, 1800*time.Millisecond)
	if err != nil {
		return err
	}

	mtu := cfg.Tun.MTU
	if mtu <= 0 {
		mtu = 1500
	}
	if out, err := exec.Command(
		"ifconfig", actualIf, "inet", darwinTunLocal, darwinTunGateway,
		"netmask", "255.255.255.252", "mtu", fmt.Sprintf("%d", mtu), "up",
	).CombinedOutput(); err != nil {
		return fmt.Errorf("ifconfig %s: %v (%s)", actualIf, err, strings.TrimSpace(string(out)))
	}

	darwinMu.Lock()
	darwinActiveIf = actualIf
	darwinBypassRoutes = nil
	if gw != "" {
		for _, ip := range collectBypassTargets(cfg) {
			if out, err := exec.Command("route", "-n", "add", "-host", ip, gw).CombinedOutput(); err == nil {
				darwinBypassRoutes = append(darwinBypassRoutes, ip)
			} else {
				logf("warn", "macOS bypass route %s пропущен: %v (%s)", ip, err, strings.TrimSpace(string(out)))
			}
		}
	}
	darwinMu.Unlock()

	for _, half := range []string{"0.0.0.0/1", "128.0.0.0/1"} {
		if out, err := exec.Command("route", "-n", "add", "-net", half, darwinTunGateway).CombinedOutput(); err != nil {
			cleanupPlatformTun(actualIf)
			return fmt.Errorf("route add %s: %v (%s)", half, err, strings.TrimSpace(string(out)))
		}
	}

	logf("info", "macOS utun маршруты применены (%s, local=%s)", actualIf, darwinTunLocal)
	return nil
}

func cleanupPlatformTun(ifName string) {
	darwinMu.Lock()
	activeIf := darwinActiveIf
	if activeIf == "" {
		activeIf = ifName
	}
	routes := append([]string(nil), darwinBypassRoutes...)
	darwinBypassRoutes = nil
	darwinActiveIf = ""
	darwinMu.Unlock()

	for _, half := range []string{"0.0.0.0/1", "128.0.0.0/1"} {
		_ = exec.Command("route", "-n", "delete", "-net", half, darwinTunGateway).Run()
	}
	for _, ip := range routes {
		_ = exec.Command("route", "-n", "delete", "-host", ip).Run()
	}
	if activeIf != "" {
		_ = exec.Command("ifconfig", activeIf, "down").Run()
	}
}

func cleanupStalePlatformTun() {
	cleanupPlatformTun("")
}

func waitForDarwinUtun(hint string, timeout time.Duration) (string, error) {
	deadline := time.Now().Add(timeout)
	for {
		if hint != "" && hint != "utun" {
			if _, err := net.InterfaceByName(hint); err == nil {
				return hint, nil
			}
		}
		if ifaces, err := net.Interfaces(); err == nil {
			// Pick the highest-numbered active utun interface with no IPv4 yet or freshly created.
			for i := len(ifaces) - 1; i >= 0; i-- {
				if strings.HasPrefix(ifaces[i].Name, "utun") {
					return ifaces[i].Name, nil
				}
			}
		}
		if time.Now().After(deadline) {
			return "", fmt.Errorf("macOS utun интерфейс не создан (нужны права root / Helper)")
		}
		time.Sleep(100 * time.Millisecond)
	}
}

func detectDarwinDefaultRoute() (gw string, ifName string, err error) {
	out, err := exec.Command("route", "-n", "get", "default").CombinedOutput()
	if err != nil {
		return "", "", err
	}
	for _, line := range strings.Split(string(out), "\n") {
		trimmed := strings.TrimSpace(line)
		if strings.HasPrefix(trimmed, "gateway:") {
			gw = strings.TrimSpace(strings.TrimPrefix(trimmed, "gateway:"))
		} else if strings.HasPrefix(trimmed, "interface:") {
			ifName = strings.TrimSpace(strings.TrimPrefix(trimmed, "interface:"))
		}
	}
	if gw == "" || ifName == "" {
		return "", "", fmt.Errorf("macOS default gateway not found")
	}
	return gw, ifName, nil
}
