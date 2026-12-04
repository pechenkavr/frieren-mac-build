package crypto

import (
	"crypto/aes"
	"crypto/cipher"
	"crypto/rand"
	"crypto/sha256"
	"encoding/base64"
	"errors"
	"fmt"
	"io"
	"net/url"
	"strings"
)

var (
	ErrUnsupportedHappCrypt = errors.New("ссылки happ://crypt4 и happ://crypt5 используют закрытый ключ Happ и не могут быть расшифрованы сторонним клиентом")
	ErrHWIDMismatch         = errors.New("эта ссылка привязана к другому устройству (HWID не совпадает)")
	ErrInvalidCryptPayload  = errors.New("некорректный формат зашифрованной ссылки FrierenVPN")
)

// Application-level symmetric key seed for frierenvpn://crypt1/ payloads.
// Can be rotated or combined with a server-issued key per build.
const frierenCryptSeed = "frieren-beyond-journeys-end-grimoire-vpn-v1"

func deriveKey(salt string) []byte {
	h := sha256.Sum256([]byte(frierenCryptSeed + ":" + salt))
	return h[:]
}

// EncryptLink encrypts a subscription URL or node URI into frierenvpn://crypt1/<payload>.
// If targetHWID is non-empty, the link is bound to that HWID.
func EncryptLink(plain string, targetHWID string) (string, error) {
	payload := plain
	if targetHWID != "" {
		payload = "hwid=" + url.QueryEscape(targetHWID) + "&data=" + url.QueryEscape(plain)
	}
	key := deriveKey("crypt1")
	block, err := aes.NewCipher(key)
	if err != nil {
		return "", err
	}
	gcm, err := cipher.NewGCM(block)
	if err != nil {
		return "", err
	}
	nonce := make([]byte, gcm.NonceSize())
	if _, err := io.ReadFull(rand.Reader, nonce); err != nil {
		return "", err
	}
	sealed := gcm.Seal(nonce, nonce, []byte(payload), nil)
	encoded := base64.RawURLEncoding.EncodeToString(sealed)
	return "frierenvpn://crypt1/" + encoded, nil
}

// DecryptLink decodes frierenvpn://crypt1/<payload> and verifies optional HWID binding.
func DecryptLink(uri string, localHWID string) (string, error) {
	lower := strings.ToLower(strings.TrimSpace(uri))
	if strings.HasPrefix(lower, "happ://crypt4/") || strings.HasPrefix(lower, "happ://crypt5/") ||
		strings.HasPrefix(lower, "happ://crypt/") || strings.HasPrefix(lower, "happ://crypto") {
		return "", ErrUnsupportedHappCrypt
	}

	const prefix = "frierenvpn://crypt1/"
	if !strings.HasPrefix(lower, prefix) {
		return "", ErrInvalidCryptPayload
	}
	raw := strings.TrimSpace(uri[len(prefix):])
	data, err := base64.RawURLEncoding.DecodeString(raw)
	if err != nil {
		data, err = base64.StdEncoding.DecodeString(raw)
		if err != nil {
			return "", fmt.Errorf("%w: %v", ErrInvalidCryptPayload, err)
		}
	}

	key := deriveKey("crypt1")
	block, err := aes.NewCipher(key)
	if err != nil {
		return "", err
	}
	gcm, err := cipher.NewGCM(block)
	if err != nil {
		return "", err
	}
	if len(data) < gcm.NonceSize() {
		return "", ErrInvalidCryptPayload
	}
	nonce, ciphertext := data[:gcm.NonceSize()], data[gcm.NonceSize():]
	plainBytes, err := gcm.Open(nil, nonce, ciphertext, nil)
	if err != nil {
		return "", fmt.Errorf("%w: %v", ErrInvalidCryptPayload, err)
	}
	plain := string(plainBytes)

	if strings.HasPrefix(plain, "hwid=") {
		vals, err := url.ParseQuery(plain)
		if err == nil {
			expectedHWID := vals.Get("hwid")
			inner := vals.Get("data")
			if expectedHWID != "" && !strings.EqualFold(expectedHWID, localHWID) {
				return "", ErrHWIDMismatch
			}
			if inner != "" {
				return inner, nil
			}
		}
	}
	return plain, nil
}

// VerifyLinkHWID checks whether a URL fragment/query enforces a specific HWID.
func VerifyLinkHWID(rawURL string, localHWID string) error {
	u, err := url.Parse(rawURL)
	if err != nil {
		return nil
	}
	expected := u.Query().Get("hwid")
	if expected == "" && strings.Contains(u.Fragment, "hwid=") {
		fragQuery := strings.TrimPrefix(u.Fragment, "?")
		if vals, err := url.ParseQuery(fragQuery); err == nil {
			expected = vals.Get("hwid")
		}
	}
	if expected != "" && !strings.EqualFold(expected, localHWID) {
		return ErrHWIDMismatch
	}
	return nil
}
