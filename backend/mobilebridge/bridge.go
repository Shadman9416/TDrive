// Package mobilebridge provides a token-authenticated loopback HTTP server
// for the mobile Flutter client to communicate with the Go backend.
package mobilebridge

import (
	"context"
	"crypto/rand"
	"crypto/subtle"
	"encoding/hex"
	"fmt"
	"io"
	"net"
	"net/http"
	"strings"
	"sync"
	"time"
)

const (
	readHeaderTimeout = 10 * time.Second
	shutdownTimeout   = 3 * time.Second
	tokenByteLen      = 32
)

// Info describes a running bridge listener and its bearer token.
type Info struct {
	Port  int    `json:"port"`
	Token string `json:"token"`
}

// Bridge manages the lifecycle of a loopback HTTP server guarded by host and
// bearer-token checks.
type Bridge struct {
	handler http.Handler

	mu   sync.Mutex
	srv  *http.Server
	ln   net.Listener
	addr string
	info Info
	done chan struct{}
}

// New creates a Bridge that mounts h under "/v1/". If h is nil, only
// /v1/status is served.
func New(h http.Handler) *Bridge {
	return &Bridge{handler: h}
}

// Start starts the loopback HTTP server on 127.0.0.1:0 with a fresh random
// bearer token. Calling Start on an already-running Bridge returns the same
// Info without restarting the server.
func (b *Bridge) Start() (Info, error) {
	b.mu.Lock()
	defer b.mu.Unlock()

	if b.srv != nil {
		return b.info, nil
	}

	token, err := generateToken()
	if err != nil {
		return Info{}, fmt.Errorf("generate token: %w", err)
	}

	ln, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		return Info{}, fmt.Errorf("listen loopback: %w", err)
	}

	tcpAddr, ok := ln.Addr().(*net.TCPAddr)
	if !ok {
		_ = ln.Close()
		return Info{}, fmt.Errorf("unexpected listener address type %T", ln.Addr())
	}

	addr := fmt.Sprintf("127.0.0.1:%d", tcpAddr.Port)
	info := Info{
		Port:  tcpAddr.Port,
		Token: token,
	}

	srv := &http.Server{
		Addr:              addr,
		Handler:           b.buildHandler(addr, token),
		ReadHeaderTimeout: readHeaderTimeout,
	}

	done := make(chan struct{})
	b.srv = srv
	b.ln = ln
	b.addr = addr
	b.info = info
	b.done = done

	go func() {
		defer close(done)
		_ = srv.Serve(ln)
	}()

	return info, nil
}

// Stop gracefully shuts down the server using a 3-second context, then closes
// any remaining connections. Stop is idempotent and safe to call before Start.
func (b *Bridge) Stop() error {
	b.mu.Lock()
	srv := b.srv
	done := b.done
	if srv == nil {
		b.mu.Unlock()
		return nil
	}
	b.srv = nil
	b.ln = nil
	b.addr = ""
	b.info = Info{}
	b.done = nil
	b.mu.Unlock()

	ctx, cancel := context.WithTimeout(context.Background(), shutdownTimeout)
	defer cancel()

	err := srv.Shutdown(ctx)
	if closeErr := srv.Close(); err == nil {
		err = closeErr
	}
	if done != nil {
		<-done
	}
	return err
}

// Addr returns "127.0.0.1:PORT" while the bridge is running, or "" otherwise.
func (b *Bridge) Addr() string {
	b.mu.Lock()
	defer b.mu.Unlock()
	return b.addr
}

func (b *Bridge) buildHandler(expectedHost, token string) http.Handler {
	tokenBytes := []byte(token)

	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Cache-Control", "no-store")
		w.Header().Set("X-Content-Type-Options", "nosniff")

		if r.Host != expectedHost {
			w.Header().Set("Content-Type", "text/plain; charset=utf-8")
			w.WriteHeader(http.StatusForbidden)
			_, _ = io.WriteString(w, "forbidden")
			return
		}

		if !validBearerToken(r.Header.Get("Authorization"), tokenBytes) {
			writeJSON(w, http.StatusUnauthorized, `{"error":"unauthorized","code":"unauthorized"}`)
			return
		}

		if r.URL.Path == "/v1/status" {
			if r.Method != http.MethodGet && r.Method != http.MethodHead {
				w.Header().Set("Allow", "GET, HEAD")
				writeJSON(w, http.StatusMethodNotAllowed, `{"error":"method not allowed","code":"method_not_allowed"}`)
				return
			}
			w.Header().Set("Content-Type", "application/json")
			w.WriteHeader(http.StatusOK)
			if r.Method != http.MethodHead {
				_, _ = io.WriteString(w, `{"ok":true}`)
			}
			return
		}

		if strings.HasPrefix(r.URL.Path, "/v1/") && b.handler != nil {
			b.handler.ServeHTTP(w, r)
			return
		}

		writeJSON(w, http.StatusNotFound, `{"error":"not found","code":"not_found"}`)
	})
}

func validBearerToken(header string, expected []byte) bool {
	const prefix = "Bearer "
	if !strings.HasPrefix(header, prefix) {
		return false
	}
	got := header[len(prefix):]
	return subtle.ConstantTimeCompare([]byte(got), expected) == 1
}

func writeJSON(w http.ResponseWriter, status int, body string) {
	w.Header().Set("Content-Type", "application/json")
	w.WriteHeader(status)
	_, _ = io.WriteString(w, body)
}

func generateToken() (string, error) {
	var buf [tokenByteLen]byte
	if _, err := rand.Read(buf[:]); err != nil {
		return "", err
	}
	return hex.EncodeToString(buf[:]), nil
}
