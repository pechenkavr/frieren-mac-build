package routing

import (
	"strings"

	"frieren.vpn/core/types"
)

// FromHappProfile converts a Happ JSON routing profile into internal RoutingConfig + DNS settings.
func FromHappProfile(p types.HappRoutingProfile, geoDir string) (types.RoutingConfig, types.DnsConfig) {
	globalProxy := !strings.EqualFold(strings.TrimSpace(p.GlobalProxy), "false")
	routeOrder := p.RouteOrder
	if routeOrder == "" {
		routeOrder = "block-proxy-direct"
	}
	domainStrategy := p.DomainStrategy
	if domainStrategy == "" {
		domainStrategy = "IPIfNonMatch"
	}

	var rules []types.RoutingRule
	appendList := func(items []string, isIP bool, action string) {
		for _, item := range items {
			item = strings.TrimSpace(item)
			if item == "" {
				continue
			}
			rt := classifyRuleType(item, isIP)
			val := stripPrefix(item)
			rules = append(rules, types.RoutingRule{
				Type:   rt,
				Value:  val,
				Action: action,
			})
		}
	}

	for _, step := range strings.Split(routeOrder, "-") {
		switch strings.ToLower(strings.TrimSpace(step)) {
		case "block":
			appendList(p.BlockSites, false, "block")
			appendList(p.BlockIP, true, "block")
		case "proxy":
			appendList(p.ProxySites, false, "proxy")
			appendList(p.ProxyIP, true, "proxy")
		case "direct":
			appendList(p.DirectSites, false, "direct")
			appendList(p.DirectIP, true, "direct")
		}
	}

	rc := types.RoutingConfig{
		Name:           p.Name,
		GlobalProxy:    globalProxy,
		RouteOrder:     routeOrder,
		DomainStrategy: domainStrategy,
		Rules:          rules,
		GeoDir:         geoDir,
	}

	dc := types.DnsConfig{
		RemoteType:   nonEmpty(p.RemoteDNSType, "DoH"),
		RemoteDomain: nonEmpty(p.RemoteDNSDomain, "https://cloudflare-dns.com/dns-query"),
		RemoteIP:     nonEmpty(p.RemoteDNSIP, "1.1.1.1"),
		DomesticType: nonEmpty(p.DomesticDNSType, "DoU"),
		DomesticIP:   nonEmpty(p.DomesticDNSIP, "77.88.8.8"),
		Hosts:        p.DnsHosts,
	}

	return rc, dc
}

func classifyRuleType(raw string, isIP bool) string {
	lower := strings.ToLower(raw)
	switch {
	case strings.HasPrefix(lower, "geosite:"):
		return "geosite"
	case strings.HasPrefix(lower, "geoip:"):
		return "geoip"
	case strings.HasPrefix(lower, "regexp:"):
		return "domain_regex"
	case strings.HasPrefix(lower, "full:"):
		return "domain"
	case strings.HasPrefix(lower, "keyword:"):
		return "domain_keyword"
	case strings.HasPrefix(lower, "domain:"):
		return "domain_suffix"
	case isIP:
		return "ip_cidr"
	default:
		return "domain_suffix"
	}
}

func stripPrefix(raw string) string {
	for _, p := range []string{"geosite:", "geoip:", "regexp:", "full:", "keyword:", "domain:"} {
		if len(raw) >= len(p) && strings.EqualFold(raw[:len(p)], p) {
			return raw[len(p):]
		}
	}
	return raw
}

func nonEmpty(v, def string) string {
	if strings.TrimSpace(v) == "" {
		return def
	}
	return v
}
