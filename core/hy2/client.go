package hy2

import (
	"context"
	go_errors "errors"
	"io"
	"math/rand"

	"github.com/apernet/quic-go"
	"github.com/xtls/xray-core/common"
	"github.com/xtls/xray-core/common/buf"
	"github.com/xtls/xray-core/common/errors"
	"github.com/xtls/xray-core/common/net"
	"github.com/xtls/xray-core/common/protocol"
	"github.com/xtls/xray-core/common/session"
	"github.com/xtls/xray-core/common/signal"
	"github.com/xtls/xray-core/common/task"
	"github.com/xtls/xray-core/core"
	"github.com/xtls/xray-core/features/policy"
	proxyhy "github.com/xtls/xray-core/proxy/hysteria"
	hyCtx "github.com/xtls/xray-core/proxy/hysteria/ctx"
	"github.com/xtls/xray-core/transport"
	"github.com/xtls/xray-core/transport/internet"
	"github.com/xtls/xray-core/transport/internet/stat"
	"google.golang.org/protobuf/proto"
	"google.golang.org/protobuf/types/known/wrapperspb"
)

// Client is a drop-in replacement for Xray's hysteria.Client that uses our
// MultiDefragger (64 concurrent PacketIDs) and our 16 KiB datagram transport.
type Client struct {
	server        *protocol.ServerSpec
	policyManager policy.Manager
}

func NewClient(ctx context.Context, config *proxyhy.ClientConfig) (*Client, error) {
	if config.Server == nil {
		return nil, errors.New("no target server found")
	}
	server, err := protocol.NewServerSpecFromPB(config.Server)
	if err != nil {
		return nil, errors.New("failed to get server spec").Base(err)
	}
	v := core.MustFromContext(ctx)
	return &Client{
		server:        server,
		policyManager: v.GetFeature(policy.ManagerType()).(policy.Manager),
	}, nil
}

func (c *Client) Process(ctx context.Context, link *transport.Link, dialer internet.Dialer) error {
	outbounds := session.OutboundsFromContext(ctx)
	ob := outbounds[len(outbounds)-1]
	if !ob.Target.IsValid() {
		return errors.New("target not specified")
	}
	ob.Name = "hysteria"
	ob.CanSpliceCopy = 3
	target := ob.Target

	conn, err := dialer.Dial(hyCtx.ContextWithRequireDatagram(ctx, target.Network == net.Network_UDP), c.server.Destination)
	if err != nil {
		return errors.New("failed to find an available destination").AtWarning().Base(err)
	}
	defer conn.Close()

	var newCtx context.Context
	var newCancel context.CancelFunc
	if session.TimeoutOnlyFromContext(ctx) {
		newCtx, newCancel = context.WithCancel(context.Background())
	}

	sessionPolicy := c.policyManager.ForLevel(0)
	ctx, cancel := context.WithCancel(ctx)
	timer := signal.CancelAfterInactivity(ctx, func() {
		cancel()
		if newCancel != nil {
			newCancel()
		}
	}, sessionPolicy.Timeouts.ConnectionIdle)

	if newCtx != nil {
		ctx = newCtx
	}

	if target.Network == net.Network_TCP {
		requestDone := func() error {
			defer timer.SetTimeout(sessionPolicy.Timeouts.DownlinkOnly)
			bw := buf.NewBufferedWriter(buf.NewWriter(conn))
			if err := proxyhy.WriteTCPRequest(bw, target.NetAddr()); err != nil {
				return errors.New("failed to write request").Base(err)
			}
			if err := bw.SetBuffered(false); err != nil {
				return err
			}
			return buf.Copy(link.Reader, bw, buf.UpdateActivity(timer))
		}
		responseDone := func() error {
			defer timer.SetTimeout(sessionPolicy.Timeouts.UplinkOnly)
			ok, msg, err := proxyhy.ReadTCPResponse(conn)
			if err != nil {
				return err
			}
			if !ok {
				return errors.New(msg)
			}
			return buf.Copy(buf.NewReader(conn), link.Writer, buf.UpdateActivity(timer))
		}
		responseDoneAndCloseWriter := task.OnSuccess(responseDone, task.Close(link.Writer))
		if err := task.Run(ctx, requestDone, responseDoneAndCloseWriter); err != nil {
			return errors.New("connection ends").Base(err)
		}
		return nil
	}

	if target.Network == net.Network_UDP {
		iConn := stat.TryUnwrapStatsConn(conn)
		if _, ok := iConn.(*InterUdpConn); !ok {
			return errors.New("udp requires frieren-hysteria udp transport")
		}
		requestDone := func() error {
			defer timer.SetTimeout(sessionPolicy.Timeouts.DownlinkOnly)
			writer := &udpWriter{
				Writer: conn,
				buf:    make([]byte, proxyhy.MaxUDPSize),
				addr:   target.NetAddr(),
			}
			return buf.Copy(link.Reader, writer, buf.UpdateActivity(timer))
		}
		responseDone := func() error {
			defer timer.SetTimeout(sessionPolicy.Timeouts.UplinkOnly)
			reader := &udpReader{
				Reader: conn,
				buf:    make([]byte, proxyhy.MaxUDPSize),
				df:     NewMultiDefragger(),
			}
			return buf.Copy(reader, link.Writer, buf.UpdateActivity(timer))
		}
		responseDoneAndCloseWriter := task.OnSuccess(responseDone, task.Close(link.Writer))
		if err := task.Run(ctx, requestDone, responseDoneAndCloseWriter); err != nil {
			return errors.New("connection ends").Base(err)
		}
		return nil
	}

	return nil
}

type udpWriter struct {
	Writer io.Writer
	buf    []byte
	addr   string
}

func (w *udpWriter) sendMsg(msg *proxyhy.UDPMessage) error {
	msgN := msg.Serialize(w.buf)
	if msgN < 0 {
		return nil
	}
	_, err := w.Writer.Write(w.buf[:msgN])
	return err
}

func (w *udpWriter) WriteMultiBuffer(mb buf.MultiBuffer) error {
	for {
		mb2, b := buf.SplitFirst(mb)
		mb = mb2
		if b == nil {
			break
		}
		addr := w.addr
		if b.UDP != nil {
			addr = b.UDP.NetAddr()
		}
		msg := &proxyhy.UDPMessage{
			SessionID: 0,
			PacketID:  0,
			FragID:    0,
			FragCount: 1,
			Addr:      addr,
			Data:      b.Bytes(),
		}
		err := w.sendMsg(msg)
		var errTooLarge *quic.DatagramTooLargeError
		if go_errors.As(err, &errTooLarge) {
			msg.PacketID = uint16(rand.Intn(0xFFFF)) + 1
			fMsgs := proxyhy.FragUDPMessage(msg, int(errTooLarge.MaxDatagramPayloadSize))
			for _, fMsg := range fMsgs {
				if err := w.sendMsg(&fMsg); err != nil {
					b.Release()
					buf.ReleaseMulti(mb)
					return err
				}
			}
		} else if err != nil {
			b.Release()
			buf.ReleaseMulti(mb)
			return err
		}
		b.Release()
	}
	return nil
}

type udpReader struct {
	Reader io.Reader
	buf    []byte
	df     *MultiDefragger
}

func (r *udpReader) ReadMultiBuffer() (buf.MultiBuffer, error) {
	for {
		n, err := r.Reader.Read(r.buf)
		if err != nil {
			return nil, err
		}
		msg, err := proxyhy.ParseUDPMessage(r.buf[:n])
		if err != nil {
			continue
		}
		dfMsg := r.df.Feed(msg)
		if dfMsg == nil {
			continue
		}
		dest, err := net.ParseDestination("udp:" + dfMsg.Addr)
		if err != nil {
			continue
		}
		buffer := buf.New()
		buffer.Write(dfMsg.Data)
		buffer.UDP = &dest
		return buf.MultiBuffer{buffer}, nil
	}
}

func init() {
	common.Must(common.RegisterConfig((*wrapperspb.BytesValue)(nil), func(ctx context.Context, cfg interface{}) (interface{}, error) {
		bv := cfg.(*wrapperspb.BytesValue)
		var hc proxyhy.ClientConfig
		if err := proto.Unmarshal(bv.Value, &hc); err != nil {
			return nil, err
		}
		return NewClient(ctx, &hc)
	}))
}
