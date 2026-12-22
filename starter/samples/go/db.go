package main

import (
	"context"
	"embed"
	"errors"
	"net"
	"net/url"
	"os"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"
)

//go:embed migrations/*.sql
var migrations embed.FS

// connect opens the pool. Encryption follows PGSSLMODE: off in .env.example,
// checked in the Dockerfile.
func connect(ctx context.Context) (*pgxpool.Pool, error) {
	address := url.URL{
		Scheme: "postgres",
		User:   url.UserPassword(os.Getenv("DB_USER"), os.Getenv("DB_PASSWORD")),
		Host:   net.JoinHostPort(os.Getenv("DB_HOST"), os.Getenv("DB_PORT")),
		Path:   os.Getenv("DB_NAME"),
	}
	return pgxpool.New(ctx, address.String())
}

// migrate runs each new file in migrations/, in name order, once. The lock
// makes tasks that start together wait for each other.
func migrate(ctx context.Context, db *pgxpool.Pool) error {
	files, err := migrations.ReadDir("migrations")
	if err != nil {
		return err
	}
	return pgx.BeginFunc(ctx, db, func(tx pgx.Tx) error {
		if _, err := tx.Exec(ctx, "SELECT pg_advisory_xact_lock(1)"); err != nil {
			return err
		}
		if _, err := tx.Exec(ctx, "CREATE TABLE IF NOT EXISTS migrations (name text PRIMARY KEY)"); err != nil {
			return err
		}
		for _, file := range files {
			var name string
			err := tx.QueryRow(ctx, "SELECT name FROM migrations WHERE name = $1", file.Name()).Scan(&name)
			if err == nil {
				continue
			}
			if !errors.Is(err, pgx.ErrNoRows) {
				return err
			}
			sql, err := migrations.ReadFile("migrations/" + file.Name())
			if err != nil {
				return err
			}
			if _, err := tx.Exec(ctx, string(sql)); err != nil {
				return err
			}
			if _, err := tx.Exec(ctx, "INSERT INTO migrations (name) VALUES ($1)", file.Name()); err != nil {
				return err
			}
		}
		return nil
	})
}
