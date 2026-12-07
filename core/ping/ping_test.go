package ping

import (
	"context"
	"testing"

	"frieren.vpn/core/types"
)

func TestPreResolveHostsIncludesTestURLAndNodes(t *testing.T) {
	hosts := preResolveHosts(context.Background(), "https://1.1.1.1/generate_204", []types.NodeTarget{
		{ID: 1, Address: "localhost", Port: 443},
	}, "")
	if _, hasIP := hosts["1.1.1.1"]; hasIP {
		t.Fatalf("literal IP should not be put into resolved hosts")
	}

	SetHostResolver(func(host string) []string {
		if host == "hy2.lte.example" {
			return []string{"203.0.113.42"}
		}
		return nil
	})
	defer SetHostResolver(nil)

	hosts2 := preResolveHosts(context.Background(), "https://1.1.1.1/generate_204", []types.NodeTarget{
		{ID: 2, Address: "hy2.lte.example", Port: 443},
	}, "")
	got := hosts2["hy2.lte.example"]
	if len(got) != 1 || got[0] != "203.0.113.42" {
		t.Fatalf("expected HostResolver IP 203.0.113.42, got %v", got)
	}
}
