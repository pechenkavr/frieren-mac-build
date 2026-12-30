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
	// Hysteria2 with port hopping, up/down bandwidth & hysteria:// scheme + remark '+' preservation
	hyHop, err := ParseNodeURI("hysteria://pw%2B1@hy.example.com:20000-30000/?insecure=true&sni=cdn.example.com&upmbps=100&downmbps=300#Turbo+Node")
	if err != nil {
		t.Fatalf("hy2 port hop failed: %v", err)
	}
	if hyHop.Port != 20000 || hyHop.Name != "Turbo+Node" {
		t.Fatalf("unexpected hyHop node: %+v", hyHop)
	}
	var hyOb map[string]any
	_ = json.Unmarshal(hyHop.OutboundJSON, &hyOb)
	hySS := hyOb["streamSettings"].(map[string]any)
	hyFM, _ := hySS["finalmask"].(map[string]any)
	hyQP, _ := hyFM["quicParams"].(map[string]any)
	if hyQP["udpHop"] == nil {
		t.Fatalf("expected finalmask.quicParams.udpHop config on port range, got %+v", hySS)
	}
	if hyQP["brutalUp"] != "100 mbps" || hyQP["brutalDown"] != "300 mbps" {
		t.Fatalf("expected brutalUp/brutalDown in quicParams, got %+v", hyQP)
	}
	if hyQP["keepAlivePeriod"] != float64(10) {
		t.Fatalf("expected keepAlivePeriod=10, got %v", hyQP["keepAlivePeriod"])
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

func TestParseAllExtendedSubscriptionFormats(t *testing.T) {
	// 1. sub://<base64> and ssconf:// and incy:// and clash://install-config?url=
	subB64 := base64.RawURLEncoding.EncodeToString([]byte("https://site.frieren.lol/sub/test123"))
	rSub := ParseInput("sub://"+subB64, "hw1")
	if rSub.Type != "subscription_url" || rSub.URL != "https://site.frieren.lol/sub/test123" {
		t.Fatalf("sub:// failed: %+v", rSub)
	}
	rSsconf := ParseInput("ssconf://example.org/outline.json", "hw1")
	if rSsconf.Type != "subscription_url" || rSsconf.URL != "https://example.org/outline.json" {
		t.Fatalf("ssconf:// failed: %+v", rSsconf)
	}
	rIncy := ParseInput("incy://add/https://site.frieren.lol/sub/abc", "hw1")
	if rIncy.Type != "subscription_url" || rIncy.URL != "https://site.frieren.lol/sub/abc" {
		t.Fatalf("incy://add failed: %+v", rIncy)
	}
	rClash := ParseInput("clash://install-config?url=https%3A%2F%2Fexample.org%2Fclash.yaml", "hw1")
	if rClash.Type != "subscription_url" || rClash.URL != "https://example.org/clash.yaml" {
		t.Fatalf("clash:// failed: %+v", rClash)
	}

	// 2. Xray JSON array format
	arrJSON := `[
		{"tag":"DE Array","protocol":"vless","settings":{"vnext":[{"address":"de.example.com","port":443,"users":[{"id":"11111111-1111-1111-1111-111111111111","encryption":"none"}]}]}},
		{"tag":"FI Array","protocol":"trojan","settings":{"servers":[{"address":"fi.example.com","port":443,"password":"pw"}]}}
	]`
	rArr := ParseInput(arrJSON, "hw1")
	if rArr.Type != "nodes" || len(rArr.Nodes) != 2 || rArr.Nodes[0].CountryCode != "DE" || rArr.Nodes[1].Protocol != "trojan" {
		t.Fatalf("JSON array parse failed: %+v", rArr)
	}

	// 3. sing-box JSON format
	sbJSON := `{
		"outbounds": [
			{"type":"selector","tag":"proxy"},
			{"type":"vless","tag":"NL SingBox","server":"nl.example.com","server_port":443,"uuid":"11111111-1111-1111-1111-111111111111","flow":"xtls-rprx-vision","tls":{"enabled":true,"server_name":"google.com","utls":{"fingerprint":"chrome"},"reality":{"enabled":true,"public_key":"PBK","short_id":"01"}}},
			{"type":"hysteria2","tag":"FI Hy2","server":"fi.example.com","server_port":443,"password":"secret","tls":{"enabled":true,"server_name":"fi.example.com","insecure":true}}
		]
	}`
	rSB := ParseInput(sbJSON, "hw1")
	if rSB.Type != "nodes" || len(rSB.Nodes) != 2 || rSB.Nodes[0].Protocol != "vless" || rSB.Nodes[1].Protocol != "hysteria" {
		t.Fatalf("sing-box parse failed: %+v", rSB)
	}

	// 4. Clash YAML format
	yamlCfg := `proxies:
  - name: "DE Clash"
    type: vless
    server: de.example.com
    port: 443
    uuid: 11111111-1111-1111-1111-111111111111
    tls: true
    servername: example.com
    client-fingerprint: chrome
    reality-opts:
      public-key: PUBKEY
      short-id: abcd
  - name: "US SS"
    type: ss
    server: us.example.com
    port: 8388
    cipher: aes-256-gcm
    password: secret
`
	rYAML := ParseInput(yamlCfg, "hw1")
	if rYAML.Type != "nodes" || len(rYAML.Nodes) != 2 || rYAML.Nodes[0].Protocol != "vless" || rYAML.Nodes[1].Protocol != "shadowsocks" {
		t.Fatalf("Clash YAML parse failed: %+v", rYAML)
	}

	// 5. WireGuard INI .conf format
	wgINI := `[Interface]
PrivateKey = PRIVKEY=
Address = 10.0.0.2/32
MTU = 1380

[Peer]
PublicKey = PUBKEY=
Endpoint = 1.2.3.4:51820
AllowedIPs = 0.0.0.0/0, ::/0
`
	rWG := ParseInput(wgINI, "hw1")
	if rWG.Type != "nodes" || len(rWG.Nodes) != 1 || rWG.Nodes[0].Protocol != "wireguard" || rWG.Nodes[0].Port != 51820 {
		t.Fatalf("WireGuard INI parse failed: %+v", rWG)
	}

	// 6. Shadowrocket base64 socks://
	creds := base64.StdEncoding.EncodeToString([]byte("alice:bob123"))
	sNode, err := ParseNodeURI("socks://" + creds + "@proxy.example.com:1080#FR%20Socks")
	if err != nil {
		t.Fatalf("base64 socks parse failed: %v", err)
	}
	var sOb map[string]any
	_ = json.Unmarshal(sNode.OutboundJSON, &sOb)
	srv := sOb["settings"].(map[string]any)["servers"].([]any)[0].(map[string]any)
	uObj := srv["users"].([]any)[0].(map[string]any)
	if uObj["user"] != "alice" || uObj["pass"] != "bob123" {
		t.Fatalf("expected decoded socks credentials, got %+v", uObj)
	}

	// 7. WireGuard with base64 reserved bytes
	wgResB64 := base64.StdEncoding.EncodeToString([]byte{1, 2, 3})
	wg2, err := ParseNodeURI("wireguard://PRIV@1.2.3.4:51820?publickey=PUB&reserved=" + wgResB64 + "#DE")
	if err != nil {
		t.Fatalf("wireguard base64 reserved failed: %v", err)
	}
	var wgOb map[string]any
	_ = json.Unmarshal(wg2.OutboundJSON, &wgOb)
	resArr := wgOb["settings"].(map[string]any)["reserved"].([]any)
	if len(resArr) != 3 || int(resArr[0].(float64)) != 1 || int(resArr[2].(float64)) != 3 {
		t.Fatalf("unexpected reserved bytes: %+v", resArr)
	}

	// 8. Exact duplicate lines in subscription list are deduplicated
	dupURI := "vless://11111111-1111-1111-1111-111111111111@cdn.example.com:443?security=tls#DE%20White"
	rDup := ParseInput(dupURI+"\n"+dupURI+"\n", "hw1")
	if rDup.Type != "nodes" || len(rDup.Nodes) != 1 {
		t.Fatalf("expected 1 deduplicated node, got %+v", rDup)
	}
}

func TestPatch1042ParserEdgeCases(t *testing.T) {
	// 1. Trojan password containing ':'
	tr, err := ParseNodeURI("trojan://user:pass:word@tr.example.com:443?security=TLS&type=WS&path=%2Fws#DE")
	if err != nil {
		t.Fatalf("trojan parse failed: %v", err)
	}
	var trOb map[string]any
	_ = json.Unmarshal(tr.OutboundJSON, &trOb)
	trSrv := trOb["settings"].(map[string]any)["servers"].([]any)[0].(map[string]any)
	if trSrv["password"] != "user:pass:word" {
		t.Fatalf("expected full trojan password with colons, got %q", trSrv["password"])
	}
	trSS := trOb["streamSettings"].(map[string]any)
	if trSS["security"] != "tls" || trSS["network"] != "ws" {
		t.Fatalf("expected lowercased security/network, got %+v", trSS)
	}

	// 2. Uppercase VMESS:// scheme
	vmJSON := `{"v":"2","ps":"NL","add":"1.2.3.4","port":"443","id":"11111111-1111-1111-1111-111111111111","net":"GRPC","tls":"tls","host":"grpc.example.com","path":"svc"}`
	vm, err := ParseNodeURI("VMESS://" + base64.StdEncoding.EncodeToString([]byte(vmJSON)))
	if err != nil {
		t.Fatalf("uppercase VMESS parse failed: %v", err)
	}
	var vmOb map[string]any
	_ = json.Unmarshal(vm.OutboundJSON, &vmOb)
	vmSS := vmOb["streamSettings"].(map[string]any)
	if vmSS["network"] != "grpc" || vmSS["grpcSettings"].(map[string]any)["authority"] != "grpc.example.com" {
		t.Fatalf("unexpected vmess grpc settings: %+v", vmSS)
	}

	// 3. Raw WireGuard Base64 key with '/' and '+' + custom AllowedIPs
	wg, err := ParseNodeURI("wg://ab/cd+ef=@1.2.3.4:51820?publickey=PUB&allowedips=10.0.0.0/8,192.168.0.0/16#WG")
	if err != nil {
		t.Fatalf("raw wireguard key parse failed: %v", err)
	}
	var wgOb map[string]any
	_ = json.Unmarshal(wg.OutboundJSON, &wgOb)
	wgSets := wgOb["settings"].(map[string]any)
	if wgSets["secretKey"] != "ab/cd+ef=" {
		t.Fatalf("expected raw secretKey preserved, got %q", wgSets["secretKey"])
	}
	peer := wgSets["peers"].([]any)[0].(map[string]any)
	aips := peer["allowedIPs"].([]any)
	if len(aips) != 2 || aips[0] != "10.0.0.0/8" || aips[1] != "192.168.0.0/16" {
		t.Fatalf("expected custom allowedIPs, got %+v", aips)
	}

	// 4. Multi-peer WireGuard INI keeps first peer
	wgMulti := `[Interface]
PrivateKey = PRIV=
Address = 10.0.0.2/32
[Peer]
PublicKey = FIRSTPUB=
Endpoint = 1.1.1.1:51820
AllowedIPs = 10.0.0.0/24
[Peer]
PublicKey = SECONDPUB=
Endpoint = 2.2.2.2:51820
`
	wgNodes := ParseWireGuardINI(wgMulti)
	if len(wgNodes) != 1 || wgNodes[0].Address != "1.1.1.1" {
		t.Fatalf("expected first peer preserved, got %+v", wgNodes)
	}

	// 5. sing-box array transport.host + reality spider_x
	sbJSON := `{"outbounds":[{"type":"vless","tag":"SB","server":"1.2.3.4","server_port":443,"uuid":"11111111-1111-1111-1111-111111111111","tls":{"enabled":true,"server_name":"s.com","reality":{"enabled":true,"public_key":"PBK","short_id":"01","spider_x":"/sp"}},"transport":{"type":"http","host":["a.com","b.com"],"path":"/p"}}]}`
	rSB := ParseJSONNodes(sbJSON)
	if len(rSB) != 1 {
		t.Fatalf("expected 1 sing-box node, got %d", len(rSB))
	}
	var sbOb map[string]any
	_ = json.Unmarshal(rSB[0].OutboundJSON, &sbOb)
	sbSS := sbOb["streamSettings"].(map[string]any)
	if sbSS["realitySettings"].(map[string]any)["spiderX"] != "/sp" {
		t.Fatalf("expected spiderX=/sp, got %+v", sbSS["realitySettings"])
	}
	if hosts := sbSS["httpSettings"].(map[string]any)["host"].([]any); len(hosts) != 2 {
		t.Fatalf("expected 2 http hosts, got %+v", hosts)
	}

	// 6. Clash YAML lowercase host header + xhttp-opts
	clashYAML := `proxies:
  - name: "XHTTP Clash"
    type: vless
    server: 1.2.3.4
    port: 443
    uuid: 11111111-1111-1111-1111-111111111111
    tls: true
    xhttp-opts:
      path: /xh
      host: xh.example.com
      mode: packet-up
`
	cNodes := ParseClashYAML(clashYAML)
	if len(cNodes) != 1 {
		t.Fatalf("expected 1 clash xhttp node, got %d", len(cNodes))
	}
	var cOb map[string]any
	_ = json.Unmarshal(cNodes[0].OutboundJSON, &cOb)
	if xh := cOb["streamSettings"].(map[string]any)["xhttpSettings"].(map[string]any); xh["mode"] != "packet-up" || xh["host"] != "xh.example.com" {
		t.Fatalf("unexpected clash xhttpSettings: %+v", xh)
	}
}
