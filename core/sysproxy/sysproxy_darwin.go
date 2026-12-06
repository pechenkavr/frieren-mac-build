//go:build darwin

package sysproxy

import (
	"fmt"
	"os/exec"
	"strings"
)

// Enable configures macOS system HTTP/HTTPS proxy on active network services via networksetup.
func Enable(httpPort int) error {
	services := activeNetworkServices()
	portStr := fmt.Sprintf("%d", httpPort)
	for _, svc := range services {
		_ = exec.Command("networksetup", "-setwebproxy", svc, "127.0.0.1", portStr).Run()
		_ = exec.Command("networksetup", "-setsecurewebproxy", svc, "127.0.0.1", portStr).Run()
		_ = exec.Command("networksetup", "-setwebproxystate", svc, "on").Run()
		_ = exec.Command("networksetup", "-setsecurewebproxystate", svc, "on").Run()
	}
	return nil
}

// Disable turns off macOS HTTP/HTTPS system proxy across active network services.
func Disable() error {
	for _, svc := range activeNetworkServices() {
		_ = exec.Command("networksetup", "-setwebproxystate", svc, "off").Run()
		_ = exec.Command("networksetup", "-setsecurewebproxystate", svc, "off").Run()
	}
	return nil
}

// DisableIfLocal turns off macOS system proxy.
func DisableIfLocal() error {
	return Disable()
}

func activeNetworkServices() []string {
	out, err := exec.Command("networksetup", "-listallnetworkservices").CombinedOutput()
	if err != nil {
		return nil
	}
	var outList []string
	for _, line := range strings.Split(string(out), "\n") {
		s := strings.TrimSpace(line)
		if s == "" || strings.HasPrefix(s, "An asterisk") || strings.HasPrefix(s, "*") {
			continue
		}
		outList = append(outList, s)
	}
	return outList
}
