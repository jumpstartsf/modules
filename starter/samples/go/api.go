package main

import (
	"encoding/json"
	"log/slog"
	"net/http"
	"time"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"
)

type note struct {
	ID        int64     `json:"id"`
	Text      string    `json:"text"`
	CreatedAt time.Time `json:"created_at"`
}

func routes(db *pgxpool.Pool) http.Handler {
	mux := http.NewServeMux()

	// The load balancer's check. It doesn't touch the database, so a database
	// problem doesn't make AWS replace every running copy of the service.
	mux.HandleFunc("GET /healthz", func(w http.ResponseWriter, _ *http.Request) {
		reply(w, http.StatusOK, map[string]string{"status": "ok"})
	})

	mux.HandleFunc("GET /notes", func(w http.ResponseWriter, r *http.Request) {
		// Query's error also comes back from CollectRows.
		rows, _ := db.Query(r.Context(), "SELECT id, text, created_at FROM notes ORDER BY id")
		notes, err := pgx.CollectRows(rows, pgx.RowToStructByPos[note])
		if err != nil {
			fail(w, err)
			return
		}
		reply(w, http.StatusOK, notes)
	})

	mux.HandleFunc("POST /notes", func(w http.ResponseWriter, r *http.Request) {
		var input struct {
			Text string `json:"text"`
		}
		body := http.MaxBytesReader(w, r.Body, 1<<20)
		if err := json.NewDecoder(body).Decode(&input); err != nil || input.Text == "" {
			reply(w, http.StatusBadRequest, map[string]string{"error": "text is required"})
			return
		}
		rows, _ := db.Query(r.Context(),
			"INSERT INTO notes (text) VALUES ($1) RETURNING id, text, created_at", input.Text)
		saved, err := pgx.CollectExactlyOneRow(rows, pgx.RowToStructByPos[note])
		if err != nil {
			fail(w, err)
			return
		}
		reply(w, http.StatusCreated, saved)
	})

	return mux
}

func reply(w http.ResponseWriter, status int, body any) {
	w.Header().Set("Content-Type", "application/json")
	w.WriteHeader(status)
	if err := json.NewEncoder(w).Encode(body); err != nil {
		slog.Error("reply", "error", err)
	}
}

func fail(w http.ResponseWriter, err error) {
	slog.Error("request failed", "error", err)
	reply(w, http.StatusInternalServerError, map[string]string{"error": "internal error"})
}
