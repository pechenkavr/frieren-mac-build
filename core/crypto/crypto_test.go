package crypto

import (
	"errors"
	"strings"
	"testing"
)

func TestEncryptDecryptRoundTrip(t *testing.T) {
	plain := "https://example.com/sub/secret-token"
	enc, err := EncryptLink(plain, "")
	if err != nil {
		t.Fatalf("EncryptLink failed: %v", err)
	}
	if !strings.HasPrefix(enc, "frierenvpn://crypt1/") {
		t.Fatalf("unexpected prefix: %s", enc)
	}

	got, err := DecryptLink(enc, "any-hwid")
	if err != nil {
		t.Fatalf("DecryptLink failed: %v", err)
	}
	if got != plain {
		t.Fatalf("want %q, got %q", plain, got)
	}
}

func TestEncryptDecryptHWIDBinding(t *testing.T) {
	plain := "https://sub.frierenvpn.example/u/42"
	enc, err := EncryptLink(plain, "device-abc-123")
	if err != nil {
		t.Fatalf("EncryptLink failed: %v", err)
	}

	// Matching HWID succeeds (case-insensitive)
	got, err := DecryptLink(enc, "DEVICE-ABC-123")
	if err != nil {
		t.Fatalf("expected matching HWID to succeed, got: %v", err)
	}
	if got != plain {
		t.Fatalf("want %q, got %q", plain, got)
	}

	// Different HWID fails with ErrHWIDMismatch
	_, err = DecryptLink(enc, "other-device-999")
	if !errors.Is(err, ErrHWIDMismatch) {
		t.Fatalf("expected ErrHWIDMismatch, got: %v", err)
	}
}

func TestUnsupportedHappCryptLinks(t *testing.T) {
	for _, uri := range []string{
		"happ://crypt4/abc123",
		"happ://crypt5/xyz789",
	} {
		_, err := DecryptLink(uri, "hw1")
		if !errors.Is(err, ErrUnsupportedHappCrypt) {
			t.Fatalf("%s: expected ErrUnsupportedHappCrypt, got %v", uri, err)
		}
	}
}

func TestVerifyLinkHWID(t *testing.T) {
	if err := VerifyLinkHWID("https://example.com/sub?hwid=hw-1", "hw-1"); err != nil {
		t.Fatalf("expected nil, got %v", err)
	}
	if err := VerifyLinkHWID("https://example.com/sub#?hwid=hw-1", "hw-2"); !errors.Is(err, ErrHWIDMismatch) {
		t.Fatalf("expected ErrHWIDMismatch, got %v", err)
	}
}
