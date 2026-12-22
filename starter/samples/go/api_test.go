package main

import (
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
)

func serve(t *testing.T) http.Handler {
	t.Helper()
	db, err := connect(t.Context())
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(db.Close)
	if err := migrate(t.Context(), db); err != nil {
		t.Fatal(err)
	}
	if _, err := db.Exec(t.Context(), "TRUNCATE notes"); err != nil {
		t.Fatal(err)
	}
	return routes(db)
}

func call(t *testing.T, api http.Handler, method, path, body string) *httptest.ResponseRecorder {
	t.Helper()
	response := httptest.NewRecorder()
	api.ServeHTTP(response, httptest.NewRequestWithContext(t.Context(), method, path, strings.NewReader(body)))
	return response
}

func TestHealthCheckPasses(t *testing.T) {
	if got := call(t, serve(t), "GET", "/healthz", ""); got.Code != http.StatusOK {
		t.Fatalf("got %d", got.Code)
	}
}

func TestNoteIsSavedAndListed(t *testing.T) {
	api := serve(t)
	if got := call(t, api, "POST", "/notes", `{"text":"hello"}`); got.Code != http.StatusCreated {
		t.Fatalf("got %d: %s", got.Code, got.Body)
	}
	var notes []note
	if err := json.Unmarshal(call(t, api, "GET", "/notes", "").Body.Bytes(), &notes); err != nil {
		t.Fatal(err)
	}
	if len(notes) != 1 || notes[0].Text != "hello" {
		t.Fatalf("got %v", notes)
	}
}

func TestEmptyNoteIsRefused(t *testing.T) {
	if got := call(t, serve(t), "POST", "/notes", `{"text":""}`); got.Code != http.StatusBadRequest {
		t.Fatalf("got %d", got.Code)
	}
}
