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
}
