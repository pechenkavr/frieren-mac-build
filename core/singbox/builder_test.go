package singbox

import (
	"encoding/json"
	"strings"
	"testing"

	"frieren.vpn/core/types"
)

func TestBuildConfigVLESSReality(t *testing.T) {
	outbound := `{
		"protocol": "vless",
		"settings": {
			"vnext": [{
				"address": "de.example.com",
				"port": 443,
				"users": [{"id": "11111111-1111-1111-1111-111111111111", "flow": "xtls-rprx-vision"}]
			}]
		},
		"streamSettings": {
			"network": "tcp",
			"security": "reality",
			"realitySettings": {
				"serverName": "yahoo.com",
				"fingerprint": "chrome",
				"publicKey": "abcdef123456",
				"shortId": "01ab"
			}
		}
	}`
	req := types.StartRequest{
		TunnelMode:   types.TunnelModeSingBox,
		OutboundJSON: json.RawMessage(outbound),
		Routing: types.RoutingConfig{
			Rules: []types.RoutingRule{
				{Type: "geosite", Value: "category-ru", Action: "direct"},
				{Type: "domain_suffix", Value: "openai.com", Action: "proxy"},
			},
		},
	}

	raw, err := BuildConfig(req, 10809, 19090)
	if err != nil {
		t.Fatalf("BuildConfig failed: %v", err)
	}
	txt := string(raw)
	for _, want := range []string{
		`"type": "vless"`,
		`"flow": "xtls-rprx-vision"`,
		`"public_key": "abcdef123456"`,
		`"type": "tun"`,
		`"stack": "mixed"`,
		`"external_controller": "127.0.0.1:19090"`,
		`".ru"`,
	} {
		if !strings.Contains(txt, want) {
			t.Fatalf("expected %s in sing-box config:\n%s", want, txt)
		}
	}
}

func TestBuildConfigHysteria2(t *testing.T) {
	outbound := `{
		"protocol": "hysteria",
		"settings": {
			"address": "fi.example.com",
			"port": 8443
		},
		"streamSettings": {
			"network": "hysteria",
			"security": "tls",
			"hysteriaSettings": {"auth": "secret-pass"},
			"tlsSettings": {"serverName": "bing.com", "allowInsecure": true}
		}
	}`
	req := types.StartRequest{
		TunnelMode:   types.TunnelModeSingBox,
		OutboundJSON: json.RawMessage(outbound),
	}
	raw, err := BuildConfig(req, 10809, 0)
	if err != nil {
		t.Fatalf("BuildConfig Hysteria2 failed: %v", err)
	}
	txt := string(raw)
	if !strings.Contains(txt, `"type": "hysteria2"`) || !strings.Contains(txt, `"password": "secret-pass"`) {
		t.Fatalf("unexpected Hysteria2 config:\n%s", txt)
	}
}

func TestBuildConfigGlobalProxyAndWireGuardEndpoint(t *testing.T) {
	wgOutbound := `{
		"protocol": "wireguard",
		"settings": {
			"secretKey": "privkey==",
			"address": ["10.0.0.2/32"],
			"mtu": 1280,
			"peers": [{
				"endpoint": "wg.example.com:51820",
				"publicKey": "pubkey=="
			}]
		}
	}`
	req := types.StartRequest{
		TunnelMode:   types.TunnelModeSingBox,
		OutboundJSON: json.RawMessage(wgOutbound),
		Routing: types.RoutingConfig{
			GlobalProxy: true,
			Rules: []types.RoutingRule{
				{Type: "geosite", Value: "category-ru", Action: "direct"},
				{Type: "domain", Value: "example.org", Action: "direct"},
			},
		},
	}
	raw, err := BuildConfig(req, 10809, 0)
	if err != nil {
		t.Fatalf("BuildConfig WireGuard failed: %v", err)
	}
	txt := string(raw)
	for _, want := range []string{
		`"endpoints"`,
		`"type": "wireguard"`,
		`"wg.example.com"`,
		`"final": "proxy"`,
		`".ru"`,
		`"example.org"`,
		`"ip_version": 6`,
	} {
		if !strings.Contains(txt, want) {
			t.Fatalf("expected %s in sing-box config:\n%s", want, txt)
		}
	}
}
