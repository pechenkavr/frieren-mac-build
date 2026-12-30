package hy2

import (
	"bytes"
	"testing"

	proxyhy "github.com/xtls/xray-core/proxy/hysteria"
)

func TestMultiDefraggerHandlesInterleavedVideoPackets(t *testing.T) {
	df := NewMultiDefragger()

	pktA := bytes.Repeat([]byte("A"), 1300)
	pktB := bytes.Repeat([]byte("B"), 1350)

	fragsA := proxyhy.FragUDPMessage(&proxyhy.UDPMessage{
		SessionID: 1, PacketID: 101, Addr: "1.2.3.4:50000", Data: pktA,
	}, 900)
	fragsB := proxyhy.FragUDPMessage(&proxyhy.UDPMessage{
		SessionID: 1, PacketID: 102, Addr: "1.2.3.4:50000", Data: pktB,
	}, 900)

	if len(fragsA) < 2 || len(fragsB) < 2 {
		t.Fatalf("expected fragmented packets, got lenA=%d lenB=%d", len(fragsA), len(fragsB))
	}

	// Interleave fragments: A0, B0, A1, B1 (Xray's 1-slot Defragger drops BOTH!).
	if got := df.Feed(&fragsA[0]); got != nil {
		t.Fatalf("expected nil on partial A0")
	}
	if got := df.Feed(&fragsB[0]); got != nil {
		t.Fatalf("expected nil on partial B0")
	}
	gotA := df.Feed(&fragsA[1])
	if gotA == nil || !bytes.Equal(gotA.Data, pktA) {
		t.Fatalf("failed to reassemble interleaved pktA")
	}
	gotB := df.Feed(&fragsB[1])
	if gotB == nil || !bytes.Equal(gotB.Data, pktB) {
		t.Fatalf("failed to reassemble interleaved pktB")
	}
}
