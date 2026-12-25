package handler

import (
	"database/sql"
	"path/filepath"
	"testing"

	"github.com/afahmip/meowth/internal/migrate"
	_ "modernc.org/sqlite"
)

// openTestDB opens a fresh, fully migrated SQLite database in a temporary
// directory, closed when the test ends.
func openTestDB(t *testing.T) *sql.DB {
	t.Helper()
	db, err := sql.Open("sqlite", filepath.Join(t.TempDir(), "test.db"))
	if err != nil {
		t.Fatal(err)
	}
	db.SetMaxOpenConns(1)
	t.Cleanup(func() { db.Close() })
	migrate.Run(db)
	return db
}
