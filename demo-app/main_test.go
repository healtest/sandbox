package main

import (
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"
)

func TestHealthEndpoint(t *testing.T) {
	h := newHandler("demo-host", time.Now().Add(-5*time.Second))
	req := httptest.NewRequest(http.MethodGet, "/health", nil)
	rec := httptest.NewRecorder()
	h.ServeHTTP(rec, req)

	if rec.Code != http.StatusOK {
		t.Fatalf("expected 200, got %d", rec.Code)
	}
	var body healthResponse
	if err := json.Unmarshal(rec.Body.Bytes(), &body); err != nil {
		t.Fatalf("invalid json response: %v", err)
	}
	if body.Status != "ok" || body.Service != serviceName || body.Hostname != "demo-host" {
		t.Fatalf("unexpected health response: %+v", body)
	}
	if _, err := time.Parse(time.RFC3339, body.Timestamp); err != nil {
		t.Fatalf("expected RFC3339 timestamp, got %q: %v", body.Timestamp, err)
	}
}

func TestEchoEndpointAndBoundedDelay(t *testing.T) {
	h := newHandler("demo-host", time.Now().Add(-2*time.Second))

	req := httptest.NewRequest(http.MethodGet, "/echo?delay_ms=25", nil)
	req.RemoteAddr = "10.10.10.10:54321"
	rec := httptest.NewRecorder()
	start := time.Now()
	h.ServeHTTP(rec, req)
	elapsed := time.Since(start)

	if rec.Code != http.StatusOK {
		t.Fatalf("expected 200, got %d", rec.Code)
	}
	if elapsed < 20*time.Millisecond {
		t.Fatalf("expected >=20ms delay, completed in %v", elapsed)
	}

	var body echoResponse
	if err := json.Unmarshal(rec.Body.Bytes(), &body); err != nil {
		t.Fatalf("invalid echo json: %v", err)
	}
	if body.RemoteIP != "10.10.10.10" || body.DelayMs != 25 || body.Path != "/echo?delay_ms=25" {
		t.Fatalf("unexpected echo payload: %+v", body)
	}
	if body.UptimeSeconds <= 0 {
		t.Fatalf("expected positive uptime_seconds, got %v", body.UptimeSeconds)
	}
}

func TestParseDelayMsBounds(t *testing.T) {
	if got := parseDelayMs(""); got != 0 {
		t.Fatalf("empty: expected 0, got %d", got)
	}
	if got := parseDelayMs("-50"); got != 0 {
		t.Fatalf("negative: expected 0, got %d", got)
	}
	if got := parseDelayMs("not-a-number"); got != 0 {
		t.Fatalf("invalid: expected 0, got %d", got)
	}
	if got := parseDelayMs("99999"); got != maxDelayMs {
		t.Fatalf("excessive: expected %d, got %d", maxDelayMs, got)
	}
	if got := parseDelayMs("250"); got != 250 {
		t.Fatalf("valid: expected 250, got %d", got)
	}
}

func TestRootSummaryAndNotFound(t *testing.T) {
	h := newHandler("demo-host", time.Now())

	req := httptest.NewRequest(http.MethodGet, "/", nil)
	rec := httptest.NewRecorder()
	h.ServeHTTP(rec, req)
	if rec.Code != http.StatusOK || !strings.Contains(rec.Body.String(), "status=ok") {
		t.Fatalf("unexpected root response: code=%d body=%q", rec.Code, rec.Body.String())
	}

	req404 := httptest.NewRequest(http.MethodGet, "/unknown", nil)
	rec404 := httptest.NewRecorder()
	h.ServeHTTP(rec404, req404)
	if rec404.Code != http.StatusNotFound {
		t.Fatalf("expected 404 for unknown path, got %d", rec404.Code)
	}
}
