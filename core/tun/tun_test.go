package tun

import (
	"encoding/json"
	"testing"

	"frieren.vpn/core/types"
)

func TestCollectBypassTargetsDeduplicatesValidIPv4(t *testing.T) {
	req := types.StartRequest{
		OutboundJSON: json.RawMessage(`{"settings":{"vnext":[{"address":"93.184.216.34"}]}}`),
		DNS: types.DnsConfig{
			RemoteIP:   "1.1.1.1",
			DomesticIP: "77.88.8.8",
		},
	}

	got := collectBypassTargets(req)
	if len(got) == 0 {
		t.Fatal("expected bypass targets, got empty slice")
	}

	seen := map[string]int{}
	for _, ip := range got {
		seen[ip]++
		if seen[ip] > 1 {
			t.Fatalf("duplicate IP %s in collectBypassTargets: %v", ip, got)
		}
	}
	if seen["93.184.216.34"] != 1 {
		t.Fatalf("expected outbound server IP in bypass targets, got: %v", got)
	}
	if seen["1.1.1.1"] != 1 || seen["77.88.8.8"] != 1 {
		t.Fatalf("expected DNS IPs in bypass targets, got: %v", got)
	}
}
