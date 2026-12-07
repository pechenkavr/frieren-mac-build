package parser

import (
	"encoding/base64"
	"encoding/json"
	"testing"

	"frieren.vpn/core/crypto"
)

func TestParseVLESSRealityAndXHTTP(t *testing.T) {
	vlessReality := "vless://11111111-1111-1111-1111-111111111111@1.2.3.4:443?encryption=none&flow=xtls-rprx-vision&security=reality&sni=google.com&fp=chrome&pbk=PUBKEY123&sid=abcd&type=tcp#%F0%9F%87%B3%F0%9F%87%B1%20NL%20Reality"
	node, err := ParseNodeURI(vlessReality)
	if err != nil {
		t.Fatalf("ParseNodeURI failed: %v", err)
	}
	if node.Protocol != "vless" || node.Address != "1.2.3.4" || node.Port != 443 {
		t.Fatalf("unexpected node metadata: %+v", node)
	}
	if node.CountryCode != "NL" {
		t.Fatalf("expected country code NL, got %q", node.CountryCode)
	}

	var ob map[string]any
	if err := json.Unmarshal(node.OutboundJSON, &ob); err != nil {
		t.Fatalf("invalid outbound JSON: %v", err)
	}
	ss := ob["streamSettings"].(map[string]any)
	if ss["security"] != "reality" {
		t.Fatalf("expected reality security, got %v", ss["security"])
	}

	vlessXhttp := "vless://22222222-2222-2222-2222-222222222222@example.org:8443?type=xhttp&path=%2Fsplit&host=cdn.example.org&mode=auto&security=tls&sni=cdn.example.org#Germany%20XHTTP"
	n2, err := ParseNodeURI(vlessXhttp)
	if err != nil {
		t.Fatalf("ParseNodeURI xhttp failed: %v", err)
	}
	if n2.CountryCode != "DE" {
		t.Fatalf("expected DE, got %q", n2.CountryCode)
	}
	var ob2 map[string]any
	_ = json.Unmarshal(n2.OutboundJSON, &ob2)
	ss2 := ob2["streamSettings"].(map[string]any)
	if ss2["network"] != "xhttp" {
		t.Fatalf("expected network xhttp, got %v", ss2["network"])
	}
}

func TestParseVMessTrojanShadowsocksHysteria2(t *testing.T) {
	vmessJSON := `{"v":"2","ps":"🇯🇵 Tokyo VMess","add":"jp.example.com","port":"443","id":"33333333-3333-3333-3333-333333333333","aid":"0","net":"ws","type":"none","host":"jp.example.com","path":"/ws","tls":"tls"}`
	vmessURI := "vmess://" + base64.StdEncoding.EncodeToString([]byte(vmessJSON))

	trojanURI := "trojan://secretpass@tr.example.com:443?sni=tr.example.com#FI%20Trojan"
	ssUser := base64.RawURLEncoding.EncodeToString([]byte("chacha20-ietf-poly1305:sspass"))
	ssURI := "ss://" + ssUser + "@ss.example.com:8388#US%20SS"
	hy2URI := "hy2://hypass@hy.example.com:443?sni=hy.example.com#SG%20Hy2"

	rawList := base64.StdEncoding.EncodeToString([]byte(
		vmessURI + "\n" + trojanURI + "\n" + ssURI + "\n" + hy2URI,
	))
	res := ParseInput(rawList, "hw1")
	if res.Type != "nodes" || len(res.Nodes) != 4 {
		t.Fatalf("expected 4 parsed nodes, got type=%s len=%d err=%s", res.Type, len(res.Nodes), res.ErrorMessage)
	}
	if res.Nodes[0].CountryCode != "JP" || res.Nodes[1].Protocol != "trojan" ||
		res.Nodes[2].Protocol != "shadowsocks" || res.Nodes[3].Protocol != "hysteria" {
		t.Fatalf("unexpected parsed protocols: %+v", res.Nodes)
	}
}

func TestParseDeepLinksRoutingAndEncrypted(t *testing.T) {
	// happ://add/ subscription
	r1 := ParseInput("happ://add/https://example.com/sub/123", "hw1")
	if r1.Type != "subscription_url" || r1.URL != "https://example.com/sub/123" {
		t.Fatalf("unexpected happ://add parse result: %+v", r1)
	}

	// frierenvpn://routing/onadd/<base64>
	routingJSON := `{"Name":"RU Direct","GlobalProxy":"true","DirectSites":["geosite:category-ru"],"DirectIp":["geoip:ru"]}`
	r2 := ParseInput("frierenvpn://routing/onadd/"+base64.StdEncoding.EncodeToString([]byte(routingJSON)), "hw1")
	if r2.Type != "routing" || !r2.AutoActivate || r2.RoutingProfile == nil || r2.RoutingProfile.Name != "RU Direct" {
		t.Fatalf("unexpected routing deeplink parse: %+v", r2)
	}

	// frierenvpn://crypt1/
	enc, err := crypto.EncryptLink("https://sub.frierenvpn.example/tok", "hw-match")
	if err != nil {
		t.Fatal(err)
	}
	r3 := ParseInput(enc, "hw-match")
	if r3.Type != "subscription_url" || r3.URL != "https://sub.frierenvpn.example/tok" {
		t.Fatalf("unexpected encrypted link parse: %+v", r3)
	}
	r4 := ParseInput(enc, "hw-wrong")
	if r4.Type != "error" || r4.ErrorCode != "HWID_MISMATCH" {
		t.Fatalf("expected HWID_MISMATCH error, got %+v", r4)
	}
}

func TestParseExtendedProtocolsAndEdgeCases(t *testing.T) {
	// Hysteria2 with port hopping & hysteria:// scheme + remark '+' preservation
	hyHop, err := ParseNodeURI("hysteria://pw%2B1@hy.example.com:20000-30000/?insecure=true&sni=cdn.example.com#Turbo+Node")
	if err != nil {
		t.Fatalf("hy2 port hop failed: %v", err)
	}
	if hyHop.Port != 20000 || hyHop.Name != "Turbo+Node" {
		t.Fatalf("unexpected hyHop node: %+v", hyHop)
	}
	var hyOb map[string]any
	_ = json.Unmarshal(hyHop.OutboundJSON, &hyOb)
	hySS := hyOb["streamSettings"].(map[string]any)
	hySet := hySS["hysteriaSettings"].(map[string]any)
	if hySet["udphop"] == nil {
		t.Fatalf("expected udphop config on port range")
	}

	// VLESS with allowInsecure=true and HTTP/2 transport (h2)
	vlessH2, err := ParseNodeURI("vless://11111111-1111-1111-1111-111111111111@h2.example.com:443?type=h2&path=%2Fh2&host=h2.example.com&security=tls&allowInsecure=true#DE+H2")
	if err != nil {
		t.Fatalf("vless h2 failed: %v", err)
	}
	var vOb map[string]any
	_ = json.Unmarshal(vlessH2.OutboundJSON, &vOb)
	vSS := vOb["streamSettings"].(map[string]any)
	if vSS["network"] != "http" {
		t.Fatalf("expected network http for type=h2, got %v", vSS["network"])
	}
	if tlsCfg := vSS["tlsSettings"].(map[string]any); tlsCfg["allowInsecure"] != true {
		t.Fatalf("expected allowInsecure=true")
	}

	// WireGuard outbound URI
	wg, err := ParseNodeURI("wireguard://qO0k8sZ3x1w2v3u4t5s6r7q8p9o0n1m2l3k4j5i6h1A%3D@wg.example.com:51820?publickey=abcDef1234567890abcDef1234567890abcDef1234A%3D&address=10.0.0.2/32&mtu=1400#WG+Node")
	if err != nil {
		t.Fatalf("wireguard parse failed: %v", err)
	}
	if wg.Protocol != "wireguard" || wg.Port != 51820 {
		t.Fatalf("unexpected wireguard node: %+v", wg)
	}
}
