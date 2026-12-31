package tun

import (
	"context"
	"encoding/json"
	"net"
	"strings"
	"time"

	"frieren.vpn/core/types"
)

func resolveOutboundIPs(cfg types.StartRequest) []string {
	var ob map[string]any
	if err := json.Unmarshal(cfg.OutboundJSON, &ob); err != nil {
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
		if peers, ok := settings["peers"].([]any); ok && len(peers) > 0 {
			if m, ok := peers[0].(map[string]any); ok {
				if ep, _ := m["endpoint"].(string); ep != "" {
					if h, _, err := net.SplitHostPort(ep); err == nil {
						host = h
					}
				}
			}
		}
	}
	host = strings.TrimSpace(host)
	if host == "" {
		return nil
	}
	if ip := net.ParseIP(host); ip != nil && ip.To4() != nil {
		return []string{ip.String()}
	}
	if pre, ok := cfg.DNS.ResolvedHosts[host]; ok && len(pre) > 0 {
		var out []string
		for _, s := range pre {
			if ip := net.ParseIP(strings.TrimSpace(s)); ip != nil && ip.To4() != nil {
				out = append(out, ip.String())
			}
		}
		if len(out) > 0 {
			return out
		}
	}

	ctx, cancel := context.WithTimeout(context.Background(), 3*time.Second)
	defer cancel()
	addrs, err := net.DefaultResolver.LookupIPAddr(ctx, host)
	if err != nil {
		return nil
	}
	var out []string
	for _, a := range addrs {
		if v4 := a.IP.To4(); v4 != nil {
			out = append(out, v4.String())
		}
	}
	return out
}

// collectBypassTargets returns only the proxy server IPv4 addresses (never public DNS resolvers
// like 1.1.1.1/8.8.8.8, which must enter TUN so Xray dns-out / FakeDNS handles DNS safely).
func collectBypassTargets(cfg types.StartRequest) []string {
	candidates := resolveOutboundIPs(cfg)
	seen := make(map[string]struct{}, len(candidates))
	out := make([]string, 0, len(candidates))
	for _, c := range candidates {
		if ip := net.ParseIP(c); ip != nil && ip.To4() != nil {
			s := ip.String()
			if _, ok := seen[s]; !ok {
				seen[s] = struct{}{}
				out = append(out, s)
			}
		}
	}
	return out
}
