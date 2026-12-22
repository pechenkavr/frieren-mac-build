package subscription

import (
	"context"
	"encoding/base64"
	"io"
	"net/http"
	"strings"
	"testing"

	"frieren.vpn/core/types"
)

type roundTripFunc func(*http.Request) (*http.Response, error)

func (f roundTripFunc) RoundTrip(r *http.Request) (*http.Response, error) { return f(r) }

func TestFetchHappHeadersAndBodyMetadata(t *testing.T) {
	var capturedHWID, capturedOS, capturedUA string

	titleB64 := "base64:" + base64.StdEncoding.EncodeToString([]byte("FrierenVPN 🪄"))
	announceB64 := "base64:" + base64.StdEncoding.EncodeToString([]byte("Режим White активен"))
	routingJSON := `{"Name":"Frieren RU","GlobalProxy":"true","DirectSites":["geosite:category-ru"],"DirectIp":["geoip:ru"]}`

	mockClient := &http.Client{
		Transport: roundTripFunc(func(r *http.Request) (*http.Response, error) {
			capturedHWID = r.Header.Get("x-hwid")
			capturedOS = r.Header.Get("x-device-os")
			capturedUA = r.Header.Get("User-Agent")

			h := make(http.Header)
			h.Set("profile-title", titleB64)
			h.Set("subscription-userinfo", "upload=100; download=900; total=10737418240; expire=1800000000")
			h.Set("profile-update-interval", "6")
			h.Set("support-url", "https://t.me/frieren_support")
			h.Set("profile-web-page-url", "https://frierenvpn.example")
			h.Set("announce", announceB64)
			h.Set("routing", "happ://routing/onadd/"+base64.RawStdEncoding.EncodeToString([]byte(routingJSON)))
			h.Set("per-app-proxy-mode", "bypass")
			h.Set("per-app-proxy-list", "ru.gosuslugi.goskey ru.yandex.taxi")
			h.Set("hide-settings", "1")
			h.Set("subscription-always-hwid-enable", "1")
			h.Set("subscription-ping-onopen-enabled", "1")

			body := "#providerid frieren_official\n" +
				"vless://11111111-1111-1111-1111-111111111111@1.2.3.4:443?security=reality&pbk=ABC#NL%20Standard\n" +
				"vless://22222222-2222-2222-2222-222222222222@5.6.7.8:443?security=tls#RU%20White\n"

			return &http.Response{
				StatusCode: http.StatusOK,
				Header:     h,
				Body:       io.NopCloser(strings.NewReader(body)),
			}, nil
		}),
	}

	res, err := FetchWithClient(context.Background(), mockClient, types.FetchSubscriptionRequest{
		URL:      "https://sub.example.com/sub/abc",
		SendHWID: true,
		Headers: types.DeviceHeaders{
			HWID:      "hwid-test-001",
			DeviceOS:  "Windows",
			UserAgent: "FrierenVPN/1.0.0",
		},
	})
	if err != nil {
		t.Fatalf("Fetch failed: %v", err)
	}

	if capturedHWID != "hwid-test-001" || capturedOS != "Windows" || capturedUA != "FrierenVPN/1.0.0" {
		t.Fatalf("unexpected request headers: hwid=%q os=%q ua=%q", capturedHWID, capturedOS, capturedUA)
	}
	if res.Meta.Title != "FrierenVPN 🪄" {
		t.Fatalf("unexpected title: %q", res.Meta.Title)
	}
	if res.Meta.Announce != "Режим White активен" {
		t.Fatalf("unexpected announce: %q", res.Meta.Announce)
	}
	if res.Meta.UserInfo == nil || res.Meta.UserInfo.Download != 900 || res.Meta.UserInfo.Total != 10737418240 {
		t.Fatalf("unexpected userinfo: %+v", res.Meta.UserInfo)
	}
	if !res.Meta.HideSettings || !res.Meta.AlwaysHWID || !res.Meta.PingOnOpen || !res.Meta.IsFrierenNative {
		t.Fatalf("expected Happ flags and Frieren native detection to be true: %+v", res.Meta)
	}
	if res.RoutingProfile == nil || res.RoutingProfile.Name != "Frieren RU" {
		t.Fatalf("expected embedded routing profile, got %+v", res.RoutingProfile)
	}
	if res.Meta.PerApp == nil || res.Meta.PerApp.Mode != "bypass" || len(res.Meta.PerApp.Identifiers) != 2 {
		t.Fatalf("expected space-separated PerApp bypass list, got %+v", res.Meta.PerApp)
	}
	if len(res.Nodes) != 2 {
		t.Fatalf("expected 2 nodes, got %d", len(res.Nodes))
	}
}

func TestFetchClashYAMLAndContentDisposition(t *testing.T) {
	mockClient := &http.Client{
		Transport: roundTripFunc(func(r *http.Request) (*http.Response, error) {
			h := make(http.Header)
			h.Set("Content-Disposition", `attachment; filename*=UTF-8''Frieren%20Clash`)
			body := "\uFEFFproxies:\n  - name: NL Clash\n    type: vless\n    server: nl.example.com\n    port: 443\n    uuid: 11111111-1111-1111-1111-111111111111\n    tls: true\n"
			return &http.Response{
				StatusCode: http.StatusOK,
				Header:     h,
				Body:       io.NopCloser(strings.NewReader(body)),
			}, nil
		}),
	}
	res, err := FetchWithClient(context.Background(), mockClient, types.FetchSubscriptionRequest{
		URL: "https://example.com/clash",
	})
	if err != nil {
		t.Fatalf("Fetch Clash YAML failed: %v", err)
	}
	if res.Meta.Title != "Frieren Clash" {
		t.Fatalf("expected Content-Disposition title, got %q", res.Meta.Title)
	}
	if len(res.Nodes) != 1 || res.Nodes[0].Protocol != "vless" {
		t.Fatalf("expected 1 Clash vless node, got %+v", res.Nodes)
	}
}
