package geo

import (
	"os"
	"path/filepath"
	"testing"
)

func TestNeedsUpdateTracksSourceURLs(t *testing.T) {
	dir := t.TempDir()

	// Missing files -> needs update
	if !NeedsUpdate(dir, "https://example.com/site.dat", "https://example.com/ip.dat") {
		t.Fatal("expected NeedsUpdate=true when geo files do not exist")
	}

	if err := os.WriteFile(filepath.Join(dir, "geoip.dat"), []byte("ip"), 0o644); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(dir, "geosite.dat"), []byte("site"), 0o644); err != nil {
		t.Fatal(err)
	}
	marker := sourceMarkerValue("https://example.com/site.dat", "https://example.com/ip.dat")
	if err := os.WriteFile(filepath.Join(dir, ".geo_source"), []byte(marker), 0o644); err != nil {
		t.Fatal(err)
	}

	// Same URLs -> cached, no re-download
	if NeedsUpdate(dir, "https://example.com/site.dat", "https://example.com/ip.dat") {
		t.Fatal("expected NeedsUpdate=false when files and .geo_source match")
	}

	// Different custom URLs -> needs update
	if !NeedsUpdate(dir, "https://other.example/site.dat", "https://example.com/ip.dat") {
		t.Fatal("expected NeedsUpdate=true when subscription geo URL changed")
	}

	// Empty URLs (3rd-party subscription without routing_profile) must NOT wipe existing valid geo files
	if NeedsUpdate(dir, "", "") {
		t.Fatal("expected NeedsUpdate=false when valid geo files exist and no custom URLs are given")
	}
}
