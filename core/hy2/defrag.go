package hy2

import (
	"time"

	proxyhy "github.com/xtls/xray-core/proxy/hysteria"
)

const (
	maxDefragSlots = 64
	defragTTL      = 5 * time.Second
)

type defragEntry struct {
	frags   []*proxyhy.UDPMessage
	count   uint8
	size    int
	created time.Time
}

// MultiDefragger reassembles fragmented Hysteria2 UDP messages across up to
// maxDefragSlots concurrent PacketIDs so interleaved or out-of-order WebRTC /
// Discord video packets are not dropped (unlike Xray's 1-slot Defragger).
type MultiDefragger struct {
	entries map[uint16]*defragEntry
}

func NewMultiDefragger() *MultiDefragger {
	return &MultiDefragger{
		entries: make(map[uint16]*defragEntry, 16),
	}
}

func (d *MultiDefragger) Feed(m *proxyhy.UDPMessage) *proxyhy.UDPMessage {
	if m == nil {
		return nil
	}
	if m.FragCount <= 1 {
		return m
	}
	if m.FragID >= m.FragCount {
		return nil
	}

	now := time.Now()
	entry, ok := d.entries[m.PacketID]
	if !ok || uint8(len(entry.frags)) != m.FragCount || now.Sub(entry.created) > defragTTL {
		if len(d.entries) >= maxDefragSlots {
			d.evictStaleOrOldest(now)
		}
		entry = &defragEntry{
			frags:   make([]*proxyhy.UDPMessage, m.FragCount),
			created: now,
		}
		d.entries[m.PacketID] = entry
	}

	if entry.frags[m.FragID] == nil {
		// Copy payload slice because caller reuses its read buffer.
		cp := *m
		cp.Data = append([]byte(nil), m.Data...)
		entry.frags[m.FragID] = &cp
		entry.count++
		entry.size += len(cp.Data)
		if int(entry.count) == len(entry.frags) {
			data := make([]byte, entry.size)
			off := 0
			for _, frag := range entry.frags {
				off += copy(data[off:], frag.Data)
			}
			delete(d.entries, m.PacketID)
			out := *m
			out.Data = data
			out.FragID = 0
			out.FragCount = 1
			return &out
		}
	}
	return nil
}

func (d *MultiDefragger) evictStaleOrOldest(now time.Time) {
	var oldestID uint16
	var oldestTime time.Time
	hasOldest := false
	for id, e := range d.entries {
		if now.Sub(e.created) > defragTTL {
			delete(d.entries, id)
			continue
		}
		if !hasOldest || e.created.Before(oldestTime) {
			oldestID = id
			oldestTime = e.created
			hasOldest = true
		}
	}
	if len(d.entries) >= maxDefragSlots && hasOldest {
		delete(d.entries, oldestID)
	}
}
