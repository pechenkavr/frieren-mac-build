package ipc

import (
	"bufio"
	"context"
	"encoding/json"
	"net"
	"testing"
	"time"

	"frieren.vpn/core/engine"
)

func TestServerShutdownAndConcurrentDispatch(t *testing.T) {
	serverConn, clientConnPipe := net.Pipe()
	defer serverConn.Close()
	defer clientConnPipe.Close()

	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()

	shutdownCh := make(chan struct{})
	srv := NewServer(nil)
	eng := engine.New(srv, nil)
	srv.SetEngine(eng)
	srv.SetShutdownFunc(func() {
		select {
		case <-shutdownCh:
		default:
			close(shutdownCh)
		}
		cancel()
	})

	cc := &clientConn{conn: serverConn}
	done := make(chan struct{})
	go func() {
		srv.handleClient(ctx, cc)
		close(done)
	}()

	_ = clientConnPipe.SetDeadline(time.Now().Add(3 * time.Second))
	reqBytes, _ := json.Marshal(map[string]any{
		"jsonrpc": "2.0",
		"id":      1,
		"method":  "core.shutdown",
		"params":  map[string]any{},
	})
	if _, err := clientConnPipe.Write(append(reqBytes, '\n')); err != nil {
		t.Fatalf("write: %v", err)
	}

	line, err := bufio.NewReader(clientConnPipe).ReadString('\n')
	if err != nil {
		t.Fatalf("read response: %v", err)
	}
	var resp rpcResponse
	if err := json.Unmarshal([]byte(line), &resp); err != nil {
		t.Fatalf("unmarshal response: %v", err)
	}
	if resp.Error != nil {
		t.Fatalf("unexpected rpc error: %+v", resp.Error)
	}
	select {
	case <-shutdownCh:
	case <-time.After(2 * time.Second):
		t.Fatal("expected shutdown callback to run")
	}
}
