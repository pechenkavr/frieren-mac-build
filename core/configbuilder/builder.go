package configbuilder

import (
	"bytes"
	"encoding/json"
	"fmt"
	"net"
	"net/url"
	"os"
	"path/filepath"
	"runtime"
	"strings"

	"frieren.vpn/core/hy2"
	"frieren.vpn/core/types"
	"github.com/xtls/xray-core/app/proxyman"
	"github.com/xtls/xray-core/common/serial"
	core "github.com/xtls/xray-core/core"
	xconf "github.com/xtls/xray-core/infra/conf"
	proxyhy "github.com/xtls/xray-core/proxy/hysteria"
	xtls "github.com/xtls/xray-core/transport/internet/tls"
	"google.golang.org/protobuf/proto"
	"google.golang.org/protobuf/types/known/wrapperspb"
)

// BuildXrayConfig generates a complete, valid Xray-core JSON configuration
// from StartRequest (outbound + routing + DNS + Fragment + Mux + Stats).
func BuildXrayConfig(req types.StartRequest) ([]byte, error) {
	return buildXrayConfigInternal(req, false)
}

func buildXrayConfigInternal(req types.StartRequest, omitInbounds bool) ([]byte, error) {
	// If this is a restricted JSON subscription containing a full Xray config, use it directly
	// after stripping deprecated allowInsecure and ensuring stats/API are injected if needed.
	if len(req.FullXrayJSON) > 0 {
		var full map[string]any
		if err := json.Unmarshal(req.FullXrayJSON, &full); err == nil {
			if obs, ok := full["outbounds"].([]any); ok {
				for _, item := range obs {
					if m, ok := item.(map[string]any); ok {
						stripAllowInsecure(m)
					}
				}
			}
			injectStatsAndPolicy(full)
			return json.MarshalIndent(full, "", "  ")
		}
	}

	var proxyOutbound map[string]any
	if err := json.Unmarshal(req.OutboundJSON, &proxyOutbound); err != nil {
		return nil, fmt.Errorf("invalid outbound JSON: %w", err)
	}
	proxyOutbound["tag"] = "proxy"
	normalizeOutbound(proxyOutbound)
	ensureHysteriaQuicParams(proxyOutbound, req.Tun.FD > 0 || runtime.GOOS == "android" || runtime.GOOS == "ios")
	replaceOutboundHostWithResolvedIP(proxyOutbound, req.DNS.ResolvedHosts, false)

	// Strip allowInsecure from JSON (removed in Xray 26 JSON parser after 2026-06-01);
	// LoadXrayConfig applies AllowInsecure on the protobuf tls.Config instead.
	stripAllowInsecure(proxyOutbound)

	directDomainStrategy := "UseIPv4"
	if req.Advanced.IPv6Mode == "enable" {
		directDomainStrategy = "UseIP"
	}

	isTunMode := req.TunnelMode == types.TunnelModeTun || req.TunnelMode == types.TunnelModeXrayTun
	// Apply Fragment via sockopt.dialerProxy -> fragment-out when enabled
	// (skip UDP-only protocols and nodes carrying their own finalmask config).
	var outbounds []any
	useGlobalFrag := req.Advanced.Fragment.Enabled && !hasFinalMask(proxyOutbound) && !isUDPOnlyOutbound(proxyOutbound)
	if useGlobalFrag {
		setOutboundSockopt(proxyOutbound, "", directDomainStrategy, "fragment")
	} else {
		ds := ""
		if isTunMode || req.Tun.OutboundInterface != "" {
			ds = directDomainStrategy
		}
		setOutboundSockopt(proxyOutbound, req.Tun.OutboundInterface, ds, "")
	}
	setOutboundTCPNoDelay(proxyOutbound)

	// Apply Mux only on compatible TCP transports (skip Vision, UDP protocols, and XHTTP).
	if req.Advanced.Mux.Enabled && !hasVisionFlow(proxyOutbound) && isMuxCompatibleOutbound(proxyOutbound) {
		concurrency := req.Advanced.Mux.Concurrency
		if concurrency <= 0 {
			concurrency = 8
		}
		proxyOutbound["mux"] = map[string]any{
			"enabled":     true,
			"concurrency": concurrency,
		}
	}

	outbounds = append(outbounds, proxyOutbound)

	directOutbound := map[string]any{
		"tag":      "direct",
		"protocol": "freedom",
		"settings": map[string]any{
			"domainStrategy": directDomainStrategy,
		},
	}
	setOutboundSockopt(directOutbound, req.Tun.OutboundInterface, "", "")
	setOutboundTCPNoDelay(directOutbound)
	outbounds = append(outbounds, directOutbound)
	outbounds = append(outbounds, map[string]any{
		"tag":      "block",
		"protocol": "blackhole",
		"settings": map[string]any{
			"response": map[string]any{"type": "http"},
		},
	})
	outbounds = append(outbounds, map[string]any{
		"tag":      "dns-out",
		"protocol": "dns",
	})

	if useGlobalFrag {
		fragSettings := map[string]any{
			"fragment": map[string]any{
				"packets":  nonEmpty(req.Advanced.Fragment.Packets, "tlshello"),
				"length":   nonEmpty(req.Advanced.Fragment.Length, "10-20"),
				"interval": nonEmpty(req.Advanced.Fragment.Interval, "10-20"),
			},
		}
		if req.Advanced.Fragment.MaxSplit != "" {
			fragSettings["fragment"].(map[string]any)["maxSplit"] = req.Advanced.Fragment.MaxSplit
		}
		fragSockopt := map[string]any{
			"tcpNoDelay": true,
		}
		if isTunMode {
			fragSockopt["domainStrategy"] = directDomainStrategy
			if req.Tun.OutboundInterface != "" {
				fragSockopt["interface"] = req.Tun.OutboundInterface
			}
		}
		outbounds = append(outbounds, map[string]any{
			"tag":      "fragment",
			"protocol": "freedom",
			"settings": fragSettings,
			"streamSettings": map[string]any{
				"sockopt": fragSockopt,
			},
		})
	}

	listenHost := "127.0.0.1"
	if req.Advanced.LanSharing {
		listenHost = "0.0.0.0"
	}
	socksPort := pickAvailablePort(listenHost, req.Advanced.SocksPort, 10808)
	httpPort := pickAvailablePort(listenHost, req.Advanced.HTTPPort, 10809)
	if httpPort == socksPort {
		httpPort = pickAvailablePort(listenHost, 0, 0)
	}
	req.Advanced.SocksPort = socksPort
	req.Advanced.HTTPPort = httpPort

	useFakeDNS := req.DNS.FakeDNS && req.TunnelMode != types.TunnelModeSystemProxy
	dnsCfgInput := req.DNS
	dnsCfgInput.FakeDNS = useFakeDNS

	// Use routeOnly=true whenever FakeDNS is off so Xray keeps the app's original
	// destination IP (eliminates redundant DNS lookups and prevents breaking IP-pinned
	// flows such as Telegram MTProto media DCs). FakeDNS requires routeOnly=false and sniffing enabled.
	destOverride := []string{"http", "tls", "quic", "fakedns"}
	if !req.Advanced.Sniffing && useFakeDNS {
		destOverride = []string{"fakedns"}
	}
	sniffing := map[string]any{
		"enabled":      req.Advanced.Sniffing || useFakeDNS,
		"destOverride": destOverride,
		"routeOnly":    !useFakeDNS,
	}

	inbounds := []any{
		map[string]any{
			"tag":      "socks-in",
			"listen":   listenHost,
			"port":     socksPort,
			"protocol": "socks",
			"settings": map[string]any{
				"auth": "noauth",
				"udp":  true,
			},
			"sniffing": sniffing,
		},
		map[string]any{
			"tag":      "http-in",
			"listen":   listenHost,
			"port":     httpPort,
			"protocol": "http",
			"sniffing": sniffing,
		},
	}
	if req.TunnelMode == types.TunnelModeXrayTun {
		defaultIf := "FrierenXrayTUN"
		switch runtime.GOOS {
		case "darwin":
			defaultIf = "utun"
		case "linux":
			defaultIf = "frieren0"
		}
		ifName := nonEmpty(req.Tun.InterfaceName, defaultIf)
		mtu := req.Tun.MTU
		if mtu <= 0 {
			mtu = 1500
		}
		inbounds = append(inbounds, map[string]any{
			"tag":      "tun-in",
			"port":     0,
			"protocol": "tun",
			"settings": map[string]any{
				"name": ifName,
				"MTU":  mtu,
			},
			"sniffing": sniffing,
		})
	}

	cfg := map[string]any{
		"outbounds": outbounds,
		"dns":       buildDNS(dnsCfgInput, req.Routing, req.Advanced.IPv6Mode),
		"routing":   buildRouting(req.Routing, dnsCfgInput),
	}

	if omitInbounds {
		cfg["log"] = map[string]any{"loglevel": "none"}
		cfg["inbounds"] = []any{}
	} else {
		logLevel := "warning"
		if req.Advanced.DisableLog {
			logLevel = "none"
		}
		cfg["log"] = map[string]any{
			"loglevel": logLevel,
		}
		cfg["inbounds"] = inbounds
		injectStatsAndPolicy(cfg)
	}

	if useFakeDNS {
		cfg["fakedns"] = []any{
			map[string]any{
				"ipPool":   "198.18.0.0/15",
				"poolSize": 65535,
			},
		}
	}

	return json.MarshalIndent(cfg, "", "  ")
}

// LoadXrayConfig builds JSON, parses it into *core.Config, and safely applies AllowInsecure
// directly on the TLS protobuf (bypassing Xray 26's JSON date check).
func LoadXrayConfig(req types.StartRequest) (*core.Config, []byte, error) {
	return loadXrayConfigInternal(req, false)
}

func loadXrayConfigInternal(req types.StartRequest, omitInbounds bool) (*core.Config, []byte, error) {
	wantAllowInsecure := req.Advanced.AllowInsecure ||
		outboundHasAllowInsecure(req.OutboundJSON) ||
		(len(req.FullXrayJSON) > 0 && bytes.Contains(req.FullXrayJSON, []byte(`"allowInsecure"`)))
	cfgBytes, err := buildXrayConfigInternal(req, omitInbounds)
	if err != nil {
		return nil, nil, err
	}
	xrayCfg, err := core.LoadConfig("json", bytes.NewReader(cfgBytes))
	if err != nil {
		return nil, cfgBytes, err
	}
	if wantAllowInsecure {
		applyAllowInsecureToConfig(xrayCfg)
	}
	upgradeHysteriaOutbounds(xrayCfg)
	return xrayCfg, cfgBytes, nil
}

// PingOutboundEntry binds a validated outbound tag to a node ID for shared-core batch pinging.
type PingOutboundEntry struct {
	NodeID        int64
	InboundTag    string
	OutboundTag   string
	AllowInsecure bool
}

// LoadMultiOutboundPingConfig builds a single lightweight *core.Config containing all
// valid node outbounds (each reachable via its own ping-in-i -> ping-out-i routing rule),
// avoiding concurrent core.New() global dnsClient/obm races.
func LoadMultiOutboundPingConfig(
	nodes []types.NodeTarget,
	resolvedHosts map[string][]string,
	directIf string,
	allowInsecure bool,
) (*core.Config, []PingOutboundEntry, error) {
	var outbounds []any
	var rules []any
	var entries []PingOutboundEntry
	allowMap := map[int]bool{}

	for i, n := range nodes {
		if len(n.OutboundJSON) == 0 {
			continue
		}
		var ob map[string]any
		if err := json.Unmarshal(n.OutboundJSON, &ob); err != nil {
			continue
		}
		normalizeOutbound(ob)
		allowIns := allowInsecure || outboundHasAllowInsecure(n.OutboundJSON)
		stripAllowInsecure(ob)
		ensureHysteriaQuicParams(ob, runtime.GOOS == "android" || runtime.GOOS == "ios")
		replaceOutboundHostWithResolvedIP(ob, resolvedHosts, true)

		inTag := fmt.Sprintf("ping-in-%d", i)
		outTag := fmt.Sprintf("ping-out-%d", i)
		ob["tag"] = outTag
		setOutboundSockopt(ob, directIf, "UseIPv4", "")
		setOutboundTCPNoDelay(ob)

		normBytes, err := json.Marshal(ob)
		if err != nil {
			continue
		}

		// Validate individually so one malformed node never breaks the batch.
		singleReq := types.StartRequest{
			NodeID:       n.ID,
			TunnelMode:   types.TunnelModeSystemProxy,
			OutboundJSON: normBytes,
			Routing:      types.RoutingConfig{GlobalProxy: true},
			DNS: types.DnsConfig{
				RemoteType:    "DoU",
				RemoteIP:      "8.8.8.8",
				DomesticIP:    "77.88.8.8",
				ResolvedHosts: resolvedHosts,
			},
			Advanced: types.AdvancedConfig{DisableLog: true},
		}
		if _, _, err := loadXrayConfigInternal(singleReq, true); err != nil {
			continue
		}

		idx := len(outbounds)
		allowMap[idx] = allowIns
		outbounds = append(outbounds, ob)
		rules = append(rules, map[string]any{
			"type":        "field",
			"inboundTag":  []string{inTag},
			"outboundTag": outTag,
		})
		entries = append(entries, PingOutboundEntry{
			NodeID:        n.ID,
			InboundTag:    inTag,
			OutboundTag:   outTag,
			AllowInsecure: allowIns,
		})
	}

	if len(outbounds) == 0 {
		return nil, nil, fmt.Errorf("no valid outbounds for ping batch")
	}

	dnsCfg := buildDNS(types.DnsConfig{
		RemoteType:    "DoU",
		RemoteIP:      "1.1.1.1",
		DomesticIP:    "77.88.8.8",
		ResolvedHosts: resolvedHosts,
	}, types.RoutingConfig{GlobalProxy: true}, "prefer_v4")

	cfgMap := map[string]any{
		"inbounds":  []any{},
		"outbounds": outbounds,
		"dns":       dnsCfg,
		"routing": map[string]any{
			"domainStrategy": "AsIs",
			"rules":          rules,
		},
	}
	cfgBytes, err := json.Marshal(cfgMap)
	if err != nil {
		return nil, nil, err
	}
	xrayCfg, err := core.LoadConfig("json", bytes.NewReader(cfgBytes))
	if err != nil {
		return nil, nil, err
	}
	for i, ob := range xrayCfg.Outbound {
		if allowMap[i] && ob.SenderSettings != nil {
			applyAllowInsecureToOutbound(ob)
		}
	}
	return xrayCfg, entries, nil
}

// normalizeOutbound upgrades legacy DB outbound schemas (e.g. pre-Xray-26 "hysteria2")
// to Xray 26's supported outbound JSON format.
func normalizeOutbound(ob map[string]any) {
	proto, _ := ob["protocol"].(string)
	if !strings.EqualFold(proto, "hysteria2") && !strings.EqualFold(proto, "hysteria") {
		return
	}
	settings, _ := ob["settings"].(map[string]any)
	addr, _ := settings["address"].(string)
	port := settings["port"]
	if addr == "" && settings != nil {
		if srvs, ok := settings["servers"].([]any); ok && len(srvs) > 0 {
			if first, ok := srvs[0].(map[string]any); ok {
				addr, _ = first["address"].(string)
				if port == nil {
					port = first["port"]
				}
			}
		}
	}
	if pStr, ok := port.(string); ok {
		var pNum int
		if _, err := fmt.Sscanf(strings.TrimSpace(pStr), "%d", &pNum); err == nil && pNum > 0 {
			port = pNum
		}
	}
	if strings.EqualFold(proto, "hysteria") {
		if settings != nil {
			settings["port"] = port
		}
		return
	}
	password, _ := settings["password"].(string)
	sni, _ := settings["sni"].(string)
	if sni == "" {
		sni = addr
	}
	insecure, _ := settings["insecure"].(bool)
	obfs, _ := settings["obfs"].(string)
	obfsPwd, _ := settings["obfs_pwd"].(string)

	// Also inspect existing streamSettings if present.
	if ss, ok := ob["streamSettings"].(map[string]any); ok {
		if password == "" {
			if hs, ok := ss["hysteriaSettings"].(map[string]any); ok {
				password, _ = hs["auth"].(string)
			}
		}
		if tlsMap, ok := ss["tlsSettings"].(map[string]any); ok {
			if sn, ok := tlsMap["serverName"].(string); ok && sn != "" {
				sni = sn
			}
			if ins, ok := tlsMap["allowInsecure"].(bool); ok && ins {
				insecure = true
			}
		}
	}

	tlsCfg := map[string]any{
		"serverName": sni,
		"alpn":       []string{"h3"},
	}
	if insecure {
		tlsCfg["allowInsecure"] = true
	}

	stream := map[string]any{
		"network":  "hysteria",
		"security": "tls",
		"hysteriaSettings": map[string]any{
			"version": 2,
			"auth":    password,
		},
		"tlsSettings": tlsCfg,
	}
	if strings.EqualFold(obfs, "salamander") && obfsPwd != "" {
		stream["finalmask"] = map[string]any{
			"udp": []any{
				map[string]any{
					"type": "salamander",
					"settings": map[string]any{
						"password": obfsPwd,
					},
				},
			},
		}
	}

	ob["protocol"] = "hysteria"
	ob["settings"] = map[string]any{
		"version": 2,
		"address": addr,
		"port":    port,
	}
	ob["streamSettings"] = stream
}

func setOutboundInterface(ob map[string]any, ifName string) {
	setOutboundSockopt(ob, ifName, "", "")
}

// ensureHysteriaQuicParams configures stable Hysteria2 QUIC parameters:
//   - migrates deprecated hysteriaSettings.{udphop,up,down,congestion} into finalmask.quicParams
//   - enables QUIC keepalive (10s) and idle timeout (30s) + UDP idle timeout (120s) to prevent
//     periodic NAT/idle stalls and Discord voice ping spikes
//   - sets disablePathMTUDiscovery=true ONLY on mobile (4G/LTE & 464XLAT), keeping PMTUD enabled
//     on desktop broadband links so large WebRTC/Discord video UDP packets avoid fragmentation.
func ensureHysteriaQuicParams(ob map[string]any, isMobile bool) {
	if ob == nil {
		return
	}
	proto, _ := ob["protocol"].(string)
	if !strings.EqualFold(proto, "hysteria") && !strings.EqualFold(proto, "hysteria2") {
		return
	}
	ss, _ := ob["streamSettings"].(map[string]any)
	if ss == nil {
		return
	}
	fm, _ := ss["finalmask"].(map[string]any)
	if fm == nil {
		fm = map[string]any{}
		ss["finalmask"] = fm
	}
	qp, _ := fm["quicParams"].(map[string]any)
	if qp == nil {
		qp = map[string]any{}
		fm["quicParams"] = qp
	}

	if hs, ok := ss["hysteriaSettings"].(map[string]any); ok {
		if _, exists := hs["udpIdleTimeout"]; !exists {
			hs["udpIdleTimeout"] = 120
		}
		// Migrate legacy fields removed from hysteriaSettings in Xray 26.
		if uh, ok := hs["udphop"]; ok {
			if _, exists := qp["udpHop"]; !exists {
				qp["udpHop"] = uh
			}
			delete(hs, "udphop")
		}
		if up, ok := hs["up"]; ok {
			if _, exists := qp["brutalUp"]; !exists {
				qp["brutalUp"] = up
			}
			delete(hs, "up")
		}
		if down, ok := hs["down"]; ok {
			if _, exists := qp["brutalDown"]; !exists {
				qp["brutalDown"] = down
			}
			delete(hs, "down")
		}
		if cc, ok := hs["congestion"]; ok {
			if _, exists := qp["congestion"]; !exists {
				qp["congestion"] = cc
			}
			delete(hs, "congestion")
		}
	}

	if _, exists := qp["keepAlivePeriod"]; !exists {
		qp["keepAlivePeriod"] = 10
	}
	if _, exists := qp["maxIdleTimeout"]; !exists {
		qp["maxIdleTimeout"] = 30
	}
	if isMobile {
		if _, exists := qp["disablePathMTUDiscovery"]; !exists {
			qp["disablePathMTUDiscovery"] = true
		}
	}
}

// replaceOutboundHostWithResolvedIP substitutes a pre-resolved IP for domains while
// preserving SNI/Host headers so cellular Android links never fail UDP/Xray DNS lookups.
func replaceOutboundHostWithResolvedIP(ob map[string]any, resolved map[string][]string, allProtocols bool) {
	if ob == nil || len(resolved) == 0 {
		return
	}
	proto, _ := ob["protocol"].(string)
	isHy := strings.EqualFold(proto, "hysteria") || strings.EqualFold(proto, "hysteria2")
	if !isHy && !allProtocols {
		return
	}
	settings, _ := ob["settings"].(map[string]any)
	if settings == nil {
		return
	}

	preserveDomainMeta := func(origHost string) {
		ss, _ := ob["streamSettings"].(map[string]any)
		if ss == nil {
			return
		}
		sec, _ := ss["security"].(string)
		if strings.EqualFold(sec, "tls") || isHy {
			tlsCfg, _ := ss["tlsSettings"].(map[string]any)
			if tlsCfg == nil {
				tlsCfg = map[string]any{}
				ss["tlsSettings"] = tlsCfg
			}
			if sn, _ := tlsCfg["serverName"].(string); strings.TrimSpace(sn) == "" {
				tlsCfg["serverName"] = origHost
			}
		} else if strings.EqualFold(sec, "reality") {
			rCfg, _ := ss["realitySettings"].(map[string]any)
			if rCfg != nil {
				if sn, _ := rCfg["serverName"].(string); strings.TrimSpace(sn) == "" {
					rCfg["serverName"] = origHost
				}
			}
		}
		if ws, ok := ss["wsSettings"].(map[string]any); ok {
			hdrs, _ := ws["headers"].(map[string]any)
			if hdrs == nil {
				if sHdrs, ok2 := ws["headers"].(map[string]string); ok2 {
					if strings.TrimSpace(sHdrs["Host"]) == "" {
						sHdrs["Host"] = origHost
					}
				} else {
					ws["headers"] = map[string]any{"Host": origHost}
				}
			} else if h, _ := hdrs["Host"].(string); strings.TrimSpace(h) == "" {
				hdrs["Host"] = origHost
			}
		}
		for _, k := range []string{"httpupgradeSettings", "xhttpSettings"} {
			if m, ok := ss[k].(map[string]any); ok {
				if h, _ := m["host"].(string); strings.TrimSpace(h) == "" {
					m["host"] = origHost
				}
			}
		}
	}

	resolveAddr := func(addr string) (string, bool) {
		addr = strings.TrimSpace(addr)
		if addr == "" || net.ParseIP(addr) != nil {
			return "", false
		}
		ips := resolved[addr]
		if len(ips) == 0 {
			return "", false
		}
		preserveDomainMeta(addr)
		return ips[0], true
	}

	for _, key := range []string{"vnext", "servers"} {
		if arr, ok := settings[key].([]any); ok {
			for _, item := range arr {
				if m, ok := item.(map[string]any); ok {
					if rawAddr, _ := m["address"].(string); rawAddr != "" {
						if ip, changed := resolveAddr(rawAddr); changed {
							m["address"] = ip
						}
					}
				}
			}
		}
	}
	if rawAddr, _ := settings["address"].(string); rawAddr != "" {
		if ip, changed := resolveAddr(rawAddr); changed {
			settings["address"] = ip
		}
	}
	if peers, ok := settings["peers"].([]any); ok {
		for _, item := range peers {
			if m, ok := item.(map[string]any); ok {
				if ep, _ := m["endpoint"].(string); ep != "" {
					if h, p, err := net.SplitHostPort(ep); err == nil && h != "" {
						if ip, changed := resolveAddr(h); changed {
							m["endpoint"] = net.JoinHostPort(ip, p)
						}
					}
				}
			}
		}
	}
}

func setOutboundSockopt(ob map[string]any, ifName, domainStrategy, dialerProxy string) {
	if ob == nil {
		return
	}
	if ifName == "" && domainStrategy == "" && dialerProxy == "" {
		return
	}
	ss, _ := ob["streamSettings"].(map[string]any)
	if ss == nil {
		ss = map[string]any{}
		ob["streamSettings"] = ss
	}
	sockopt, _ := ss["sockopt"].(map[string]any)
	if sockopt == nil {
		sockopt = map[string]any{}
		ss["sockopt"] = sockopt
	}
	if ifName != "" {
		if _, exists := sockopt["interface"]; !exists {
			sockopt["interface"] = ifName
		}
	}
	if domainStrategy != "" {
		if _, exists := sockopt["domainStrategy"]; !exists {
			sockopt["domainStrategy"] = domainStrategy
		}
	}
	if dialerProxy != "" {
		sockopt["dialerProxy"] = dialerProxy
	}
}

func stripAllowInsecure(ob map[string]any) {
	if ss, ok := ob["streamSettings"].(map[string]any); ok {
		if tlsCfg, ok := ss["tlsSettings"].(map[string]any); ok {
			delete(tlsCfg, "allowInsecure")
		}
	}
}

func outboundHasAllowInsecure(raw json.RawMessage) bool {
	var ob map[string]any
	if err := json.Unmarshal(raw, &ob); err != nil {
		return false
	}
	normalizeOutbound(ob)
	if ss, ok := ob["streamSettings"].(map[string]any); ok {
		if tlsCfg, ok := ss["tlsSettings"].(map[string]any); ok {
			v, _ := tlsCfg["allowInsecure"].(bool)
			return v
		}
	}
	return false
}

func applyAllowInsecureToConfig(cfg *core.Config) {
	for _, ob := range cfg.Outbound {
		applyAllowInsecureToOutbound(ob)
	}
}

// upgradeHysteriaOutbounds rewires stock Xray Hysteria2 outbounds to our core/hy2
// transport+proxy (16 KiB MaxDatagramFrameSize, 64-slot MultiDefragger, 4 MiB UDP
// socket buffers, 4096-deep UDP channel, 10s QUIC keepalive) so Discord screen share
// and WebRTC voice run smoothly without fragmentation drops or ping spikes.
func upgradeHysteriaOutbounds(cfg *core.Config) {
	if cfg == nil {
		return
	}
	for _, ob := range cfg.Outbound {
		if ob == nil || ob.ProxySettings == nil || ob.SenderSettings == nil {
			continue
		}
		proxyInst, err := ob.ProxySettings.GetInstance()
		if err != nil {
			continue
		}
		hc, ok := proxyInst.(*proxyhy.ClientConfig)
		if !ok {
			continue
		}
		senderInst, err := ob.SenderSettings.GetInstance()
		if err != nil {
			continue
		}
		sc, ok := senderInst.(*proxyman.SenderConfig)
		if !ok || sc.StreamSettings == nil || !strings.EqualFold(sc.StreamSettings.ProtocolName, "hysteria") {
			continue
		}
		raw, err := proto.Marshal(hc)
		if err != nil {
			continue
		}
		sc.StreamSettings.ProtocolName = hy2.ProtocolName
		for _, ts := range sc.StreamSettings.TransportSettings {
			if strings.EqualFold(ts.ProtocolName, "hysteria") {
				ts.ProtocolName = hy2.ProtocolName
			}
		}
		ob.SenderSettings = serial.ToTypedMessage(sc)
		ob.ProxySettings = serial.ToTypedMessage(&wrapperspb.BytesValue{Value: raw})
	}
}

func applyAllowInsecureToOutbound(ob *core.OutboundHandlerConfig) {
	if ob.SenderSettings == nil {
		return
	}
	inst, err := ob.SenderSettings.GetInstance()
	if err != nil {
		return
	}
	sc, ok := inst.(*proxyman.SenderConfig)
	if !ok || sc.StreamSettings == nil {
		return
	}
	changed := false
	for i, sec := range sc.StreamSettings.SecuritySettings {
		secInst, err := sec.GetInstance()
		if err != nil {
			continue
		}
		if tlsCfg, ok := secInst.(*xtls.Config); ok {
			tlsCfg.AllowInsecure = true
			sc.StreamSettings.SecuritySettings[i] = serial.ToTypedMessage(tlsCfg)
			changed = true
		}
	}
	if changed {
		ob.SenderSettings = serial.ToTypedMessage(sc)
	}
}

func pickAvailablePort(host string, preferred, fallback int) int {
	candidates := []int{}
	if preferred > 0 {
		candidates = append(candidates, preferred)
	} else if fallback > 0 {
		candidates = append(candidates, fallback)
	}
	for _, p := range candidates {
		if ln, err := net.Listen("tcp", fmt.Sprintf("%s:%d", host, p)); err == nil {
			_ = ln.Close()
			return p
		}
	}
	if ln, err := net.Listen("tcp", fmt.Sprintf("%s:0", host)); err == nil {
		port := ln.Addr().(*net.TCPAddr).Port
		_ = ln.Close()
		return port
	}
	if preferred > 0 {
		return preferred
	}
	return fallback
}

func isValidGeoRule(geoDir, ruleType, val string) bool {
	if geoDir == "" {
		return false
	}
	prev := os.Getenv("XRAY_LOCATION_ASSET")
	_ = os.Setenv("XRAY_LOCATION_ASSET", filepath.Clean(geoDir))
	defer func() {
		if prev != "" {
			_ = os.Setenv("XRAY_LOCATION_ASSET", prev)
		}
	}()

	rule := map[string]any{
		"type":        "field",
		"outboundTag": "direct",
	}
	if ruleType == "geoip" {
		rule["ip"] = []string{val}
	} else {
		rule["domain"] = []string{val}
	}
	raw, _ := json.Marshal(rule)
	rc := &xconf.RouterConfig{
		RuleList: []json.RawMessage{raw},
	}
	_, err := rc.Build()
	return err == nil
}

func hasGeoAsset(geoDir, file string) bool {
	if geoDir == "" {
		return false
	}
	st, err := os.Stat(filepath.Join(geoDir, file))
	return err == nil && !st.IsDir() && st.Size() > 0
}

func resolveDnsEndpoint(dnsType, domain, ip, defaultDomain, defaultIP string) (addr, host, resolvedIP string) {
	t := strings.ToUpper(strings.TrimSpace(dnsType))
	d := strings.TrimSpace(domain)
	i := strings.TrimSpace(ip)
	if t == "DOU" || t == "UDP" {
		target := nonEmpty(i, defaultIP)
		return target, "", target
	}
	// Xray 26 has no native tls:// (DoT) DNS client; fall back cleanly to DoH if a DoH URL
	// is supplied or to classic UDP IP so config loading never fails.
	if t == "DOT" {
		if strings.HasPrefix(strings.ToLower(d), "https://") || strings.HasPrefix(strings.ToLower(d), "https+local://") {
			if u, err := url.Parse(d); err == nil && u.Hostname() != "" {
				return d, u.Hostname(), i
			}
			return d, "", i
		}
		target := nonEmpty(i, defaultIP)
		return target, "", target
	}
	if d == "" {
		if i != "" {
			if t == "DOH" {
				return fmt.Sprintf("https://%s/dns-query", i), "", i
			}
			return i, "", i
		}
		d = defaultDomain
	}
	lower := strings.ToLower(d)
	if t == "DOH" && !strings.Contains(lower, "://") {
		d = "https://" + strings.TrimSuffix(d, "/") + "/dns-query"
	}
	if u, err := url.Parse(d); err == nil && u.Hostname() != "" {
		h := u.Hostname()
		if net.ParseIP(h) != nil {
			return d, "", h
		}
		return d, h, i
	}
	if net.ParseIP(d) != nil {
		return d, "", d
	}
	if d != "" {
		return d, "", i
	}
	target := nonEmpty(i, defaultIP)
	return target, "", target
}

var knownDoHHosts = map[string][]string{
	"cloudflare-dns.com":        {"1.1.1.1", "1.0.0.1"},
	"dns.google":                {"8.8.8.8", "8.8.4.4"},
	"common.dot.dns.yandex.net": {"77.88.8.8", "77.88.8.1"},
	"dns.quad9.net":             {"9.9.9.9", "149.112.112.112"},
	"dns10.quad9.net":           {"149.112.112.10", "9.9.9.10"},
}

func isThrottledDomesticDNS(addr, host, ip string) bool {
	lowerAddr := strings.ToLower(addr)
	lowerHost := strings.ToLower(host)
	return strings.Contains(lowerAddr, "quad9.net") ||
		strings.Contains(lowerHost, "quad9.net") ||
		strings.Contains(lowerAddr, "common.dot.dns.yandex.net") ||
		strings.Contains(lowerHost, "common.dot.dns.yandex.net") ||
		ip == "149.112.112.10" || ip == "149.112.112.112" || ip == "9.9.9.9" || ip == "9.9.9.10"
}

func buildDNS(d types.DnsConfig, r types.RoutingConfig, ipv6Mode string) map[string]any {
	remoteAddr, remoteHost, remoteIP := resolveDnsEndpoint(
		d.RemoteType,
		d.RemoteDomain,
		d.RemoteIP,
		"https://cloudflare-dns.com/dns-query",
		"1.1.1.1",
	)
	domesticAddr, domesticHost, domesticIP := resolveDnsEndpoint(
		d.DomesticType,
		d.DomesticDomain,
		d.DomesticIP,
		"",
		"77.88.8.8",
	)
	hasGeoSite := hasGeoAsset(r.GeoDir, "geosite.dat")

	var directDomains []string
	for _, rule := range orderRulesByRouteOrder(r.Rules, r.RouteOrder) {
		if rule.Action == "direct" {
			if rule.Type == "geosite" {
				if !hasGeoSite {
					continue
				}
				formatted := formatXrayRuleValue(rule)
				if !isValidGeoRule(r.GeoDir, "geosite", formatted) {
					continue
				}
			}
			if formatted := formatXrayRuleValue(rule); formatted != "" && !strings.HasPrefix(rule.Type, "ip") && rule.Type != "geoip" {
				directDomains = append(directDomains, formatted)
			}
		}
	}

	// Xray infra/conf/dns.go only accepts UseIP / UseIPv4 / UseIPv6 / UseSys
	// ("UseIPv4v6" silently becomes USE_IP and triggers slow AAAA lookups on IPv4-only links).
	qs := "UseIPv4"
	if ipv6Mode == "enable" {
		qs = "UseIP"
	}

	servers := []any{}
	if d.FakeDNS {
		servers = append(servers, "fakedns")
	}
	servers = append(servers, map[string]any{
		"address":       remoteAddr,
		"timeoutMs":     3000,
		"queryStrategy": qs,
	})
	if len(directDomains) == 0 && hasGeoSite && isValidGeoRule(r.GeoDir, "geosite", "geosite:private") {
		directDomains = []string{"geosite:private"}
	}
	if len(directDomains) > 0 {
		// Quad9 and Yandex DoH (common.dot.dns.yandex.net) frequently stall or time out on
		// mobile/TSPU links. Put fast plain-UDP Yandex DNS (77.88.8.8) first and mark
		// domain-scoped servers skipFallback=true so foreign domains never hit domestic DNS.
		if isThrottledDomesticDNS(domesticAddr, domesticHost, domesticIP) {
			servers = append(servers, map[string]any{
				"address":       "77.88.8.8",
				"domains":       directDomains,
				"skipFallback":  true,
				"timeoutMs":     2000,
				"queryStrategy": qs,
			})
		}
		if domesticAddr != "77.88.8.8" || !isThrottledDomesticDNS(domesticAddr, domesticHost, domesticIP) {
			servers = append(servers, map[string]any{
				"address":       domesticAddr,
				"domains":       directDomains,
				"skipFallback":  true,
				"timeoutMs":     2000,
				"queryStrategy": qs,
			})
		}
	}

	dnsCfg := map[string]any{
		"servers":                servers,
		"queryStrategy":          qs,
		"disableCache":           d.DisableCache,
		"serveStale":             !d.DisableCache,
		"disableFallbackIfMatch": true,
		"enableParallelQuery":    false,
	}
	hosts := map[string]any{}
	for k, v := range knownDoHHosts {
		cp := make([]string, len(v))
		copy(cp, v)
		hosts[k] = cp
	}
	// Apply pre-resolved hosts first, then keep explicit DNS IPs authoritative so
	// ISP DNS responses can never poison DoH endpoints like cloudflare-dns.com or Yandex DoH.
	for k, ips := range d.ResolvedHosts {
		if len(ips) == 0 {
			continue
		}
		if _, isStaticDefault := knownDoHHosts[strings.ToLower(k)]; isStaticDefault {
			continue
		}
		hosts[k] = ips
	}
	// Never let a mismatched default RemoteDNSIP/DomesticDNSIP overwrite a known DoH host
	// (e.g. common.dot.dns.yandex.net + RemoteDNSIP=1.1.1.1 would send Yandex SNI to Cloudflare).
	if remoteHost != "" && net.ParseIP(remoteIP) != nil {
		if _, isKnown := knownDoHHosts[strings.ToLower(remoteHost)]; !isKnown {
			hosts[remoteHost] = []string{remoteIP}
		}
	}
	if domesticHost != "" && net.ParseIP(domesticIP) != nil {
		if _, isKnown := knownDoHHosts[strings.ToLower(domesticHost)]; !isKnown {
			hosts[domesticHost] = []string{domesticIP}
		}
	}
	for k, v := range d.Hosts {
		if strings.Contains(v, ",") {
			var parts []string
			for _, item := range strings.Split(v, ",") {
				if t := strings.TrimSpace(item); t != "" {
					parts = append(parts, t)
				}
			}
			if len(parts) > 0 {
				hosts[k] = parts
				continue
			}
		}
		hosts[k] = v
	}
	dnsCfg["hosts"] = hosts
	return dnsCfg
}

func buildRouting(r types.RoutingConfig, d types.DnsConfig) map[string]any {
	strategy := nonEmpty(r.DomainStrategy, "IPIfNonMatch")
	hasGeoIP := hasGeoAsset(r.GeoDir, "geoip.dat")
	hasGeoSite := hasGeoAsset(r.GeoDir, "geosite.dat")

	var rules []any
	// Always pass client DNS queries from local inbounds (including native xray tun-in) through dns-out.
	rules = append(rules, map[string]any{
		"type":        "field",
		"inboundTag":  []string{"socks-in", "http-in", "tun-in"},
		"port":        "53",
		"network":     "tcp,udp",
		"outboundTag": "dns-out",
	})
	// Local/private IP ranges always direct
	if hasGeoIP && isValidGeoRule(r.GeoDir, "geoip", "geoip:private") {
		rules = append(rules, map[string]any{
			"type":        "field",
			"ip":          []string{"geoip:private"},
			"outboundTag": "direct",
		})
	} else {
		rules = append(rules, map[string]any{
			"type": "field",
			"ip": []string{
				"10.0.0.0/8", "172.16.0.0/12", "192.168.0.0/16", "127.0.0.0/8",
				"169.254.0.0/16", "fc00::/7", "fe80::/10", "::1/128",
			},
			"outboundTag": "direct",
		})
	}

	// Pin Remote DNS endpoint to proxy and Domestic DNS endpoint to direct before user rules
	// (prevents block-direct-proxy / TSPU throttling from breaking DoH lookups).
	_, remoteHost, remoteIP := resolveDnsEndpoint(
		d.RemoteType, d.RemoteDomain, d.RemoteIP,
		"https://cloudflare-dns.com/dns-query", "1.1.1.1",
	)
	_, domesticHost, domesticIP := resolveDnsEndpoint(
		d.DomesticType, d.DomesticDomain, d.DomesticIP,
		"", "77.88.8.8",
	)
	if remoteHost != "" {
		rules = append(rules, map[string]any{
			"type":        "field",
			"domain":      []string{"full:" + remoteHost},
			"port":        "53,443",
			"outboundTag": "proxy",
		})
	}
	if net.ParseIP(remoteIP) != nil {
		rules = append(rules, map[string]any{
			"type":        "field",
			"ip":          []string{remoteIP},
			"port":        "53,443",
			"outboundTag": "proxy",
		})
	}
	if domesticHost != "" && !strings.EqualFold(domesticHost, remoteHost) {
		rules = append(rules, map[string]any{
			"type":        "field",
			"domain":      []string{"full:" + domesticHost},
			"port":        "53,443",
			"outboundTag": "direct",
		})
	}
	if net.ParseIP(domesticIP) != nil && domesticIP != remoteIP {
		rules = append(rules, map[string]any{
			"type":        "field",
			"ip":          []string{domesticIP},
			"port":        "53,443",
			"outboundTag": "direct",
		})
	}
	if isThrottledDomesticDNS("", domesticHost, domesticIP) && remoteIP != "77.88.8.8" {
		rules = append(rules, map[string]any{
			"type":        "field",
			"ip":          []string{"77.88.8.8"},
			"port":        "53",
			"outboundTag": "direct",
		})
	}

	for _, rule := range orderRulesByRouteOrder(r.Rules, r.RouteOrder) {
		val := formatXrayRuleValue(rule)
		if val == "" {
			continue
		}
		if rule.Type == "geoip" {
			if !hasGeoIP || !isValidGeoRule(r.GeoDir, "geoip", val) {
				continue
			}
		}
		if rule.Type == "geosite" {
			if !hasGeoSite || !isValidGeoRule(r.GeoDir, "geosite", val) {
				continue
			}
		}
		entry := map[string]any{
			"type":        "field",
			"outboundTag": nonEmpty(rule.Action, "proxy"),
		}
		if rule.Type == "ip_cidr" || rule.Type == "geoip" {
			entry["ip"] = []string{val}
		} else {
			entry["domain"] = []string{val}
		}
		rules = append(rules, entry)
	}

	// Default catch-all rule
	defaultTag := "proxy"
	if !r.GlobalProxy {
		defaultTag = "direct"
	}
	rules = append(rules, map[string]any{
		"type":        "field",
		"network":     "tcp,udp",
		"outboundTag": defaultTag,
	})

	return map[string]any{
		"domainStrategy": strategy,
		"domainMatcher":  "hybrid",
		"rules":          rules,
	}
}

func orderRulesByRouteOrder(rules []types.RoutingRule, routeOrder string) []types.RoutingRule {
	if len(rules) <= 1 || strings.TrimSpace(routeOrder) == "" {
		return rules
	}
	parts := strings.Split(strings.ToLower(strings.TrimSpace(routeOrder)), "-")
	rank := map[string]int{}
	idx := 0
	for _, p := range parts {
		p = strings.TrimSpace(p)
		if p == "block" || p == "proxy" || p == "direct" {
			if _, exists := rank[p]; !exists {
				rank[p] = idx
				idx++
			}
		}
	}
	if len(rank) == 0 {
		return rules
	}
	buckets := make([][]types.RoutingRule, idx+1)
	for _, rule := range rules {
		act := strings.ToLower(strings.TrimSpace(rule.Action))
		if act == "" {
			act = "proxy"
		}
		if r, ok := rank[act]; ok {
			buckets[r] = append(buckets[r], rule)
		} else {
			buckets[idx] = append(buckets[idx], rule)
		}
	}
	out := make([]types.RoutingRule, 0, len(rules))
	for _, b := range buckets {
		out = append(out, b...)
	}
	return out
}

func formatXrayRuleValue(rule types.RoutingRule) string {
	v := strings.TrimSpace(rule.Value)
	if v == "" {
		return ""
	}
	switch rule.Type {
	case "geosite":
		return "geosite:" + strings.TrimPrefix(v, "geosite:")
	case "geoip":
		return "geoip:" + strings.TrimPrefix(v, "geoip:")
	case "domain":
		return "full:" + strings.TrimPrefix(v, "full:")
	case "domain_suffix":
		return "domain:" + strings.TrimPrefix(v, "domain:")
	case "domain_keyword":
		return "keyword:" + strings.TrimPrefix(v, "keyword:")
	case "domain_regex":
		return "regexp:" + strings.TrimPrefix(v, "regexp:")
	case "ip_cidr":
		return v
	default:
		return v
	}
}

func hasFinalMask(ob map[string]any) bool {
	if ss, ok := ob["streamSettings"].(map[string]any); ok {
		_, exists := ss["finalmask"]
		return exists
	}
	return false
}

func isUDPOnlyOutbound(ob map[string]any) bool {
	proto, _ := ob["protocol"].(string)
	p := strings.ToLower(strings.TrimSpace(proto))
	return p == "wireguard" || p == "hysteria" || p == "hysteria2"
}

func isMuxCompatibleOutbound(ob map[string]any) bool {
	if isUDPOnlyOutbound(ob) {
		return false
	}
	proto, _ := ob["protocol"].(string)
	switch strings.ToLower(strings.TrimSpace(proto)) {
	case "vless", "vmess", "trojan", "shadowsocks":
	default:
		return false
	}
	if ss, ok := ob["streamSettings"].(map[string]any); ok {
		if netType, _ := ss["network"].(string); strings.EqualFold(netType, "xhttp") || strings.EqualFold(netType, "splithttp") {
			return false
		}
	}
	return true
}

func hasVisionFlow(ob map[string]any) bool {
	settings, ok := ob["settings"].(map[string]any)
	if !ok {
		return false
	}
	vnext, ok := settings["vnext"].([]any)
	if !ok {
		return false
	}
	for _, n := range vnext {
		nm, ok := n.(map[string]any)
		if !ok {
			continue
		}
		users, ok := nm["users"].([]any)
		if !ok {
			continue
		}
		for _, u := range users {
			um, ok := u.(map[string]any)
			if !ok {
				continue
			}
			if flow, _ := um["flow"].(string); strings.Contains(flow, "vision") {
				return true
			}
		}
	}
	return false
}

func setOutboundTCPNoDelay(ob map[string]any) {
	if ob == nil {
		return
	}
	ss, _ := ob["streamSettings"].(map[string]any)
	if ss == nil {
		ss = map[string]any{}
		ob["streamSettings"] = ss
	}
	sockopt, _ := ss["sockopt"].(map[string]any)
	if sockopt == nil {
		sockopt = map[string]any{}
		ss["sockopt"] = sockopt
	}
	if _, exists := sockopt["tcpNoDelay"]; !exists {
		sockopt["tcpNoDelay"] = true
	}
}

func injectStatsAndPolicy(cfg map[string]any) {
	cfg["stats"] = map[string]any{}
	cfg["policy"] = map[string]any{
		"levels": map[string]any{
			"0": map[string]any{
				"handshake":    6,
				"connIdle":     300,
				"uplinkOnly":   2,
				"downlinkOnly": 5,
				"bufferSize":   512,
			},
		},
		"system": map[string]any{
			"statsOutboundUplink":   true,
			"statsOutboundDownlink": true,
		},
	}
}

func nonEmpty(v, def string) string {
	if strings.TrimSpace(v) == "" {
		return def
	}
	return v
}
