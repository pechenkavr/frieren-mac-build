package hy2

import (
	"context"
	go_tls "crypto/tls"
	"encoding/binary"
	"io"
	"math/rand"
	"net/http"
	"net/url"
	"reflect"
	"strconv"
	"sync"
	"time"

	"github.com/apernet/quic-go"
	"github.com/apernet/quic-go/http3"
	"github.com/apernet/quic-go/quicvarint"
	"github.com/xtls/xray-core/common"
	"github.com/xtls/xray-core/common/errors"
	"github.com/xtls/xray-core/common/net"
	"github.com/xtls/xray-core/common/net/cnc"
	"github.com/xtls/xray-core/common/protocol"
	"github.com/xtls/xray-core/common/task"
	hyCtx "github.com/xtls/xray-core/proxy/hysteria/ctx"
	"github.com/xtls/xray-core/transport/internet"
	"github.com/xtls/xray-core/transport/internet/finalmask"
	hytransport "github.com/xtls/xray-core/transport/internet/hysteria"
	"github.com/xtls/xray-core/transport/internet/hysteria/congestion"
	"github.com/xtls/xray-core/transport/internet/hysteria/padding"
	"github.com/xtls/xray-core/transport/internet/hysteria/udphop"
	"github.com/xtls/xray-core/transport/internet/stat"
	"github.com/xtls/xray-core/transport/internet/tls"
)

const (
	// ProtocolName is the custom Xray transport name registered by core/hy2.
	ProtocolName = "frieren-hysteria"

	closeErrCodeOK            = 0x100
	closeErrCodeProtocolError = 0x101

	// MaxDatagramFrameSize advertises 16 KiB in QUIC transport parameters (matching
	// official apernet/hysteria2) instead of Xray-core's hardcoded 1200 bytes.
	// This allows the Hysteria2 server to send 1200-1350B Discord/WebRTC video RTP
	// packets unfragmented in a single QUIC datagram.
	MaxDatagramFrameSize = 16384

	udpMessageChanSize = 4096
	udpSocketBufSize   = 4 * 1024 * 1024 // 4 MiB OS UDP socket buffer (prevents 64 KiB Winsock drops)

	frameTypeTCPRequest = 0x401
)

var authRequestPadding = padding.Padding{Min: 256, Max: 2048}

type interConn struct {
	stream *quic.Stream
	local  net.Addr
	remote net.Addr
	client bool
	mutex  sync.Mutex
	user   *protocol.MemoryUser
}

func (i *interConn) User() *protocol.MemoryUser { return i.user }
func (i *interConn) Read(b []byte) (int, error) { return i.stream.Read(b) }
func (i *interConn) Write(b []byte) (int, error) {
	if i.client {
		i.mutex.Lock()
		defer i.mutex.Unlock()
		if i.client {
			buf := make([]byte, 0, quicvarint.Len(frameTypeTCPRequest)+len(b))
			buf = quicvarint.Append(buf, frameTypeTCPRequest)
			buf = append(buf, b...)
			if _, err := i.stream.Write(buf); err != nil {
				return 0, err
			}
			i.client = false
			return len(b), nil
		}
	}
	return i.stream.Write(b)
}
func (i *interConn) Close() error                       { i.stream.CancelRead(0); return i.stream.Close() }
func (i *interConn) LocalAddr() net.Addr                { return i.local }
func (i *interConn) RemoteAddr() net.Addr               { return i.remote }
func (i *interConn) SetDeadline(t time.Time) error      { return i.stream.SetDeadline(t) }
func (i *interConn) SetReadDeadline(t time.Time) error  { return i.stream.SetReadDeadline(t) }
func (i *interConn) SetWriteDeadline(t time.Time) error { return i.stream.SetWriteDeadline(t) }

// InterUdpConn represents a single multiplexed Hysteria2 UDP session over QUIC datagrams.
type InterUdpConn struct {
	conn      *quic.Conn
	local     net.Addr
	remote    net.Addr
	id        uint32
	ch        chan []byte
	closed    bool
	closeFunc func()
	user      *protocol.MemoryUser
}

func (i *InterUdpConn) User() *protocol.MemoryUser { return i.user }
func (i *InterUdpConn) Read(p []byte) (int, error) {
	b, ok := <-i.ch
	if !ok {
		return 0, io.EOF
	}
	n := copy(p, b)
	if n != len(b) {
		return 0, io.ErrShortBuffer
	}
	return n, nil
}
func (i *InterUdpConn) Write(p []byte) (int, error) {
	binary.BigEndian.PutUint32(p, i.id)
	if err := i.conn.SendDatagram(p); err != nil {
		return 0, err
	}
	return len(p), nil
}
func (i *InterUdpConn) Close() error                     { i.closeFunc(); return nil }
func (i *InterUdpConn) LocalAddr() net.Addr              { return i.local }
func (i *InterUdpConn) RemoteAddr() net.Addr             { return i.remote }
func (i *InterUdpConn) SetDeadline(time.Time) error      { return nil }
func (i *InterUdpConn) SetReadDeadline(time.Time) error  { return nil }
func (i *InterUdpConn) SetWriteDeadline(time.Time) error { return nil }

type udpSessionManagerClient struct {
	conn   *quic.Conn
	m      map[uint32]*InterUdpConn
	next   uint32
	closed bool
	mutex  sync.RWMutex
}

func (m *udpSessionManagerClient) closeLocked(udpConn *InterUdpConn) {
	if !udpConn.closed {
		udpConn.closed = true
		close(udpConn.ch)
		delete(m.m, udpConn.id)
	}
}

func (m *udpSessionManagerClient) run() {
	for {
		d, err := m.conn.ReceiveDatagram(context.Background())
		if err != nil {
			break
		}
		if len(d) < 4 {
			continue
		}
		id := binary.BigEndian.Uint32(d[:4])
		m.feed(id, d)
	}

	m.mutex.Lock()
	defer m.mutex.Unlock()
	m.closed = true
	for _, udpConn := range m.m {
		m.closeLocked(udpConn)
	}
}

func (m *udpSessionManagerClient) udp() (*InterUdpConn, error) {
	m.mutex.Lock()
	defer m.mutex.Unlock()
	if m.closed {
		return nil, errors.New("closed")
	}
	udpConn := &InterUdpConn{
		conn:   m.conn,
		local:  m.conn.LocalAddr(),
		remote: m.conn.RemoteAddr(),
		id:     m.next,
		ch:     make(chan []byte, udpMessageChanSize),
	}
	udpConn.closeFunc = func() {
		m.mutex.Lock()
		defer m.mutex.Unlock()
		m.closeLocked(udpConn)
	}
	m.m[m.next] = udpConn
	m.next++
	return udpConn, nil
}

func (m *udpSessionManagerClient) feed(id uint32, d []byte) {
	m.mutex.RLock()
	defer m.mutex.RUnlock()
	udpConn, ok := m.m[id]
	if !ok {
		return
	}
	select {
	case udpConn.ch <- d:
	default:
	}
}

func tuneUDPSocketBuffers(pc net.PacketConn) {
	type bufSetter interface {
		SetReadBuffer(bytes int) error
		SetWriteBuffer(bytes int) error
	}
	if bs, ok := pc.(bufSetter); ok {
		_ = bs.SetReadBuffer(udpSocketBufSize)
		_ = bs.SetWriteBuffer(udpSocketBufSize)
	}
}

type quicClient struct {
	ctx            context.Context
	dest           net.Destination
	pktConn        net.PacketConn
	conn           *quic.Conn
	config         *hytransport.Config
	tlsConfig      *go_tls.Config
	socketConfig   *internet.SocketConfig
	udpmaskManager *finalmask.UdpmaskManager
	quicParams     *internet.QuicParams

	udpSM *udpSessionManagerClient
	mutex sync.Mutex
}

func (c *quicClient) status() hytransport.Status {
	if c.conn == nil {
		return hytransport.StatusUnknown
	}
	select {
	case <-c.conn.Context().Done():
		return hytransport.StatusInactive
	default:
		return hytransport.StatusActive
	}
}

func (c *quicClient) close() {
	if c.conn != nil {
		_ = c.conn.CloseWithError(closeErrCodeOK, "")
	}
	if c.pktConn != nil {
		_ = c.pktConn.Close()
	}
	c.pktConn = nil
	c.conn = nil
	c.udpSM = nil
}

func (c *quicClient) dial() error {
	status := c.status()
	if status == hytransport.StatusActive {
		return nil
	}
	if status == hytransport.StatusInactive {
		c.close()
	}

	quicParams := c.quicParams
	if quicParams == nil {
		quicParams = &internet.QuicParams{}
	}
	if quicParams.UdpHop == nil {
		quicParams.UdpHop = &internet.UdpHop{}
	}

	var index int
	if len(quicParams.UdpHop.Ports) > 0 {
		index = rand.Intn(len(quicParams.UdpHop.Ports))
		c.dest.Port = net.Port(quicParams.UdpHop.Ports[index])
	}

	raw, err := internet.DialSystem(c.ctx, c.dest, c.socketConfig)
	if err != nil {
		return errors.New("failed to dial to dest").Base(err)
	}

	var pktConn net.PacketConn
	var remote *net.UDPAddr
	switch conn := raw.(type) {
	case *internet.PacketConnWrapper:
		pktConn = conn.PacketConn
		remote = conn.RemoteAddr().(*net.UDPAddr)
	case *net.UDPConn:
		pktConn = conn
		remote = conn.RemoteAddr().(*net.UDPAddr)
	case *cnc.Connection:
		fakeConn := &internet.FakePacketConn{Conn: conn}
		pktConn = fakeConn
		remote = fakeConn.RemoteAddr().(*net.UDPAddr)
		if len(quicParams.UdpHop.Ports) > 0 {
			raw.Close()
			return errors.New("udphop requires being at the outermost level")
		}
	default:
		raw.Close()
		return errors.New("unknown conn ", reflect.TypeOf(conn))
	}

	tuneUDPSocketBuffers(pktConn)

	if len(quicParams.UdpHop.Ports) > 0 {
		addr := &udphop.UDPHopAddr{
			IP:    remote.IP,
			Ports: quicParams.UdpHop.Ports,
		}
		pktConn, err = udphop.NewUDPHopPacketConn(addr, index, quicParams.UdpHop.IntervalMin, quicParams.UdpHop.IntervalMax, c.udphopDialer, pktConn)
		if err != nil {
			raw.Close()
			return errors.New("udphop err").Base(err)
		}
	}

	if c.udpmaskManager != nil {
		pktConn, err = c.udpmaskManager.WrapPacketConnClient(pktConn)
		if err != nil {
			raw.Close()
			return errors.New("mask err").Base(err)
		}
	}

	quicConfig := &quic.Config{
		InitialStreamReceiveWindow:     quicParams.InitStreamReceiveWindow,
		MaxStreamReceiveWindow:         quicParams.MaxStreamReceiveWindow,
		InitialConnectionReceiveWindow: quicParams.InitConnReceiveWindow,
		MaxConnectionReceiveWindow:     quicParams.MaxConnReceiveWindow,
		MaxIdleTimeout:                 time.Duration(quicParams.MaxIdleTimeout) * time.Second,
		KeepAlivePeriod:                time.Duration(quicParams.KeepAlivePeriod) * time.Second,
		DisablePathMTUDiscovery:        quicParams.DisablePathMtuDiscovery,
		EnableDatagrams:                true,
		MaxDatagramFrameSize:           MaxDatagramFrameSize,
		DisablePathManager:             true,
	}
	if quicParams.InitStreamReceiveWindow == 0 {
		quicConfig.InitialStreamReceiveWindow = 8388608
	}
	if quicParams.MaxStreamReceiveWindow == 0 {
		quicConfig.MaxStreamReceiveWindow = 8388608
	}
	if quicParams.InitConnReceiveWindow == 0 {
		quicConfig.InitialConnectionReceiveWindow = 8388608 * 5 / 2
	}
	if quicParams.MaxConnReceiveWindow == 0 {
		quicConfig.MaxConnectionReceiveWindow = 8388608 * 5 / 2
	}
	if quicParams.MaxIdleTimeout == 0 {
		quicConfig.MaxIdleTimeout = 30 * time.Second
	}
	if quicParams.KeepAlivePeriod == 0 {
		quicConfig.KeepAlivePeriod = 10 * time.Second
	}

	var quicConn *quic.Conn
	rt := &http3.Transport{
		TLSClientConfig: c.tlsConfig,
		QUICConfig:      quicConfig,
		Dial: func(ctx context.Context, _ string, tlsCfg *go_tls.Config, cfg *quic.Config) (*quic.Conn, error) {
			qc, err := quic.DialEarly(ctx, pktConn, remote, tlsCfg, cfg)
			if err != nil {
				return nil, err
			}
			quicConn = qc
			return qc, nil
		},
	}
	req := &http.Request{
		Method: http.MethodPost,
		URL: &url.URL{
			Scheme: "https",
			Host:   hytransport.URLHost,
			Path:   hytransport.URLPath,
		},
		Header: http.Header{
			hytransport.RequestHeaderAuth:   []string{c.config.Auth},
			hytransport.CommonHeaderCCRX:    []string{strconv.FormatUint(quicParams.BrutalDown, 10)},
			hytransport.CommonHeaderPadding: []string{authRequestPadding.String()},
		},
	}
	resp, err := rt.RoundTrip(req)
	if err != nil {
		if quicConn != nil {
			_ = quicConn.CloseWithError(closeErrCodeProtocolError, "")
		}
		_ = pktConn.Close()
		return errors.New("RoundTrip err").Base(err)
	}
	if resp.StatusCode != hytransport.StatusAuthOK {
		_ = quicConn.CloseWithError(closeErrCodeProtocolError, "")
		_ = pktConn.Close()
		return errors.New("auth failed")
	}
	_ = resp.Body.Close()

	serverUdp, _ := strconv.ParseBool(resp.Header.Get(hytransport.ResponseHeaderUDPEnabled))
	serverAuto := resp.Header.Get(hytransport.CommonHeaderCCRX)
	serverDown, _ := strconv.ParseUint(serverAuto, 10, 64)

	switch quicParams.Congestion {
	case "reno":
	case "bbr":
		congestion.UseBBR(quicConn)
	case "brutal", "":
		if serverAuto == "auto" || quicParams.BrutalUp == 0 || serverDown == 0 {
			congestion.UseBBR(quicConn)
		} else {
			congestion.UseBrutal(quicConn, min(quicParams.BrutalUp, serverDown))
		}
	case "force-brutal":
		congestion.UseBrutal(quicConn, quicParams.BrutalUp)
	}

	c.pktConn = pktConn
	c.conn = quicConn
	if serverUdp {
		c.udpSM = &udpSessionManagerClient{
			conn: quicConn,
			m:    make(map[uint32]*InterUdpConn),
			next: 1,
		}
		go c.udpSM.run()
	}
	return nil
}

func (c *quicClient) clean() {
	c.mutex.Lock()
	defer c.mutex.Unlock()
	if c.status() == hytransport.StatusInactive {
		c.close()
	}
}

func (c *quicClient) tcp() (stat.Connection, error) {
	c.mutex.Lock()
	defer c.mutex.Unlock()
	if err := c.dial(); err != nil {
		return nil, err
	}
	stream, err := c.conn.OpenStream()
	if err != nil {
		return nil, err
	}
	return &interConn{
		stream: stream,
		local:  c.conn.LocalAddr(),
		remote: c.conn.RemoteAddr(),
		client: true,
	}, nil
}

func (c *quicClient) udp() (stat.Connection, error) {
	c.mutex.Lock()
	defer c.mutex.Unlock()
	if err := c.dial(); err != nil {
		return nil, err
	}
	if c.udpSM == nil {
		return nil, errors.New("server does not support udp")
	}
	return c.udpSM.udp()
}

func (c *quicClient) setCtx(ctx context.Context) {
	c.mutex.Lock()
	defer c.mutex.Unlock()
	c.ctx = ctx
}

func (c *quicClient) udphopDialer(addr *net.UDPAddr) (net.PacketConn, error) {
	c.mutex.Lock()
	defer c.mutex.Unlock()
	if c.status() != hytransport.StatusActive {
		return nil, errors.New("skip hop: disconnected QUIC")
	}
	raw, err := internet.DialSystem(c.ctx, net.UDPDestination(net.IPAddress(addr.IP), net.Port(addr.Port)), c.socketConfig)
	if err != nil {
		if raw != nil {
			raw.Close()
		}
		return nil, err
	}
	var pktConn net.PacketConn
	switch conn := raw.(type) {
	case *internet.PacketConnWrapper:
		pktConn = conn.PacketConn
	case *net.UDPConn:
		pktConn = conn
	default:
		raw.Close()
		return nil, errors.New("unsupported udphop conn ", reflect.TypeOf(conn))
	}
	tuneUDPSocketBuffers(pktConn)
	return pktConn, nil
}

type clientManager struct {
	m     map[string]*quicClient
	mutex sync.Mutex
}

func (m *clientManager) clean() {
	m.mutex.Lock()
	defer m.mutex.Unlock()
	for _, c := range m.m {
		c.clean()
	}
}

func (m *clientManager) closeAll() {
	m.mutex.Lock()
	defer m.mutex.Unlock()
	for k, c := range m.m {
		c.close()
		delete(m.m, k)
	}
}

// CloseAll tears down all cached Hysteria2 QUIC connections and UDP sockets.
// Must be called when stopping the VPN engine to avoid leaked sockets or stale sessions.
func CloseAll() {
	if manager != nil {
		manager.closeAll()
	}
}

var manager *clientManager

// Dial implements internet.dialFunc for our upgraded Hysteria2 transport.
func Dial(ctx context.Context, dest net.Destination, streamSettings *internet.MemoryStreamConfig) (stat.Connection, error) {
	tlsConfig := tls.ConfigFromStreamSettings(streamSettings)
	if tlsConfig == nil {
		return nil, errors.New("tls config is nil")
	}
	requireDatagram := hyCtx.RequireDatagramFromContext(ctx)
	addr := dest.NetAddr()
	config := streamSettings.ProtocolSettings.(*hytransport.Config)
	ifName := ""
	if streamSettings.SocketSettings != nil {
		ifName = streamSettings.SocketSettings.Interface
	}
	key := addr + "|" + config.Auth + "|" + tlsConfig.ServerName + "|" + strconv.FormatBool(tlsConfig.AllowInsecure) + "|" + ifName

	manager.mutex.Lock()
	c, ok := manager.m[key]
	if !ok {
		dest.Network = net.Network_UDP
		c = &quicClient{
			ctx:            ctx,
			dest:           dest,
			config:         config,
			tlsConfig:      tlsConfig.GetTLSConfig(),
			socketConfig:   streamSettings.SocketSettings,
			udpmaskManager: streamSettings.UdpmaskManager,
			quicParams:     streamSettings.QuicParams,
		}
		manager.m[key] = c
	}
	c.setCtx(ctx)
	manager.mutex.Unlock()

	if requireDatagram {
		return c.udp()
	}
	return c.tcp()
}

func init() {
	manager = &clientManager{
		m: make(map[string]*quicClient),
	}
	(&task.Periodic{
		Interval: 30 * time.Second,
		Execute: func() error {
			manager.clean()
			return nil
		},
	}).Start()
	common.Must(internet.RegisterProtocolConfigCreator(ProtocolName, func() interface{} {
		return new(hytransport.Config)
	}))
	common.Must(internet.RegisterTransportDialer(ProtocolName, Dial))
}
