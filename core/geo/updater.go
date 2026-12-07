package geo

import (
	"context"
	"fmt"
	"io"
	"net/http"
	"os"
	"path/filepath"
	"strings"
	"time"

	"frieren.vpn/core/types"
)

const (
	DefaultGeoSiteURL = "https://github.com/Loyalsoldier/v2ray-rules-dat/releases/latest/download/geosite.dat"
	DefaultGeoIPURL   = "https://github.com/Loyalsoldier/v2ray-rules-dat/releases/latest/download/geoip.dat"
)

// ProgressFunc receives periodic download progress events.
type ProgressFunc func(types.DownloadProgress)

func resolveURLs(geositeURL, geoipURL string) (string, string) {
	if geositeURL == "" {
		geositeURL = DefaultGeoSiteURL
	}
	if geoipURL == "" {
		geoipURL = DefaultGeoIPURL
	}
	return geositeURL, geoipURL
}

func sourceMarkerValue(geositeURL, geoipURL string) string {
	site, ip := resolveURLs(geositeURL, geoipURL)
	return site + "|" + ip
}

// Status inspects geoip.dat and geosite.dat in targetDir.
func Status(targetDir string) (ipExists, siteExists bool, ipSize, siteSize int64) {
	if targetDir == "" {
		return false, false, 0, 0
	}
	if st, err := os.Stat(filepath.Join(targetDir, "geoip.dat")); err == nil && !st.IsDir() && st.Size() > 0 {
		ipExists = true
		ipSize = st.Size()
	}
	if st, err := os.Stat(filepath.Join(targetDir, "geosite.dat")); err == nil && !st.IsDir() && st.Size() > 0 {
		siteExists = true
		siteSize = st.Size()
	}
	return
}

// NeedsUpdate returns true when either geo file is missing/empty or a caller
// explicitly specifies custom Geo URLs that differ from the saved .geo_source marker.
// When no custom URLs are requested and valid geo files already exist on disk,
// we never clobber them back to defaults (e.g. when adding/refreshing a 3rd-party subscription).
func NeedsUpdate(targetDir, geositeURL, geoipURL string) bool {
	if targetDir == "" {
		return false
	}
	ipOk, siteOk, _, _ := Status(targetDir)
	if !ipOk || !siteOk {
		return true
	}
	hasCustom := strings.TrimSpace(geositeURL) != "" || strings.TrimSpace(geoipURL) != ""
	if !hasCustom {
		return false
	}
	markerBytes, err := os.ReadFile(filepath.Join(targetDir, ".geo_source"))
	if err != nil {
		return true
	}
	return string(markerBytes) != sourceMarkerValue(geositeURL, geoipURL)
}

// Update downloads geosite.dat and geoip.dat atomically into targetDir.
func Update(ctx context.Context, geositeURL, geoipURL, targetDir string) error {
	return UpdateWithProgress(ctx, geositeURL, geoipURL, targetDir, nil)
}

// UpdateWithProgress downloads geosite.dat and geoip.dat atomically while reporting progress.
func UpdateWithProgress(ctx context.Context, geositeURL, geoipURL, targetDir string, onProgress ProgressFunc) error {
	if targetDir == "" {
		return fmt.Errorf("targetDir is empty")
	}
	if err := os.MkdirAll(targetDir, 0o755); err != nil {
		return err
	}
	effSite, effIP := resolveURLs(geositeURL, geoipURL)
	if err := downloadAtomic(ctx, "geosite", "geosite.dat", effSite, filepath.Join(targetDir, "geosite.dat"), onProgress); err != nil {
		return fmt.Errorf("geosite.dat: %w", err)
	}
	if err := downloadAtomic(ctx, "geoip", "geoip.dat", effIP, filepath.Join(targetDir, "geoip.dat"), onProgress); err != nil {
		return fmt.Errorf("geoip.dat: %w", err)
	}
	_ = os.WriteFile(filepath.Join(targetDir, ".geo_source"), []byte(effSite+"|"+effIP), 0o644)
	return nil
}

func downloadAtomic(ctx context.Context, task, label, urlStr, dst string, onProgress ProgressFunc) error {
	emit := func(bytes, total int64, done bool, errMsg string) {
		if onProgress == nil {
			return
		}
		pct := -1.0
		if total > 0 {
			pct = float64(bytes) * 100.0 / float64(total)
			if pct > 100 {
				pct = 100
			}
		} else if done && errMsg == "" {
			pct = 100
		}
		onProgress(types.DownloadProgress{
			Task:       task,
			Label:      label,
			Bytes:      bytes,
			TotalBytes: total,
			Percent:    pct,
			Done:       done,
			Error:      errMsg,
		})
	}

	client := &http.Client{Timeout: 120 * time.Second}
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, urlStr, nil)
	if err != nil {
		emit(0, -1, true, err.Error())
		return err
	}
	resp, err := client.Do(req)
	if err != nil {
		emit(0, -1, true, err.Error())
		return err
	}
	defer resp.Body.Close()

	if resp.StatusCode < 200 || resp.StatusCode >= 300 {
		err := fmt.Errorf("HTTP %d", resp.StatusCode)
		emit(0, -1, true, err.Error())
		return err
	}

	total := resp.ContentLength
	emit(0, total, false, "")

	tmp := dst + ".tmp"
	f, err := os.Create(tmp)
	if err != nil {
		emit(0, total, true, err.Error())
		return err
	}

	var downloaded int64
	lastEmit := time.Now()
	buf := make([]byte, 32*1024)
	for {
		n, readErr := resp.Body.Read(buf)
		if n > 0 {
			if _, wErr := f.Write(buf[:n]); wErr != nil {
				_ = f.Close()
				_ = os.Remove(tmp)
				emit(downloaded, total, true, wErr.Error())
				return wErr
			}
			downloaded += int64(n)
			if time.Since(lastEmit) >= 120*time.Millisecond {
				emit(downloaded, total, false, "")
				lastEmit = time.Now()
			}
		}
		if readErr == io.EOF {
			break
		}
		if readErr != nil {
			_ = f.Close()
			_ = os.Remove(tmp)
			emit(downloaded, total, true, readErr.Error())
			return readErr
		}
	}

	if err := f.Close(); err != nil {
		_ = os.Remove(tmp)
		emit(downloaded, total, true, err.Error())
		return err
	}
	if err := os.Rename(tmp, dst); err != nil {
		emit(downloaded, total, true, err.Error())
		return err
	}
	emit(downloaded, total, true, "")
	return nil
}
