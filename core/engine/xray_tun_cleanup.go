package engine

import (
	"context"
	"io"
	"reflect"
	"unsafe"

	core "github.com/xtls/xray-core/core"
	"github.com/xtls/xray-core/features/inbound"
	"github.com/xtls/xray-core/proxy"
)

// closeXrayTunInbound works around an upstream Xray-core v1.260327.0 bug where
// proxy/tun.Handler does not implement Close(), leaking the gVisor stack and
// underlying OS TUN adapter (WinTUN session/handle) on Instance.Close().
// Without closing it, subsequent Xray TUN starts fail with ERROR_ALREADY_INITIALIZED
// and Sing-box / gVisor TUN fail with "The object already exists".
func closeXrayTunInbound(inst *core.Instance) {
	if inst == nil {
		return
	}
	defer func() {
		_ = recover()
	}()

	im, ok := inst.GetFeature(inbound.ManagerType()).(inbound.Manager)
	if !ok || im == nil {
		return
	}
	h, err := im.GetHandler(context.Background(), "tun-in")
	if err != nil || h == nil {
		return
	}

	type inboundGetter interface {
		GetInbound() proxy.Inbound
	}
	getter, ok := h.(inboundGetter)
	if !ok {
		return
	}
	p := getter.GetInbound()
	if p == nil {
		return
	}

	// If a future Xray-core version implements Close() on tun.Handler directly, use it.
	if closer, ok := p.(io.Closer); ok {
		_ = closer.Close()
		return
	}

	// Extract unexported Handler.stack (*stackGVisor) and stackGVisor.tun (*WindowsTun / etc.)
	rv := reflect.ValueOf(p)
	if rv.Kind() != reflect.Ptr || rv.IsNil() {
		return
	}
	elem := rv.Elem()
	if elem.Kind() != reflect.Struct {
		return
	}
	stackField := elem.FieldByName("stack")
	if !stackField.IsValid() || stackField.IsNil() {
		return
	}
	stackIface := readUnexportedInterface(stackField)
	if stackIface == nil {
		return
	}

	// Grab stackGVisor.tun BEFORE closing stack so we can end the WinTUN session & close the adapter.
	var tunCloser io.Closer
	sv := reflect.ValueOf(stackIface)
	if sv.Kind() == reflect.Ptr && !sv.IsNil() && sv.Elem().Kind() == reflect.Struct {
		tunField := sv.Elem().FieldByName("tun")
		if tunField.IsValid() && !tunField.IsNil() {
			if tc, ok := readUnexportedInterface(tunField).(io.Closer); ok {
				tunCloser = tc
			}
		}
	}

	if sc, ok := stackIface.(io.Closer); ok {
		_ = sc.Close()
	}
	if tunCloser != nil {
		_ = tunCloser.Close()
	}
}

func readUnexportedInterface(v reflect.Value) any {
	if !v.CanAddr() {
		return nil
	}
	return reflect.NewAt(v.Type(), unsafe.Pointer(v.UnsafeAddr())).Elem().Interface()
}
