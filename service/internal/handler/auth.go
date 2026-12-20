package handler

import (
	"context"
	"net/http"
	"strconv"

	"github.com/afahmip/meowth/internal/store"
)

const userIDHeader = "X-User-ID"

type userIDKey struct{}

// WithUser identifies the caller from the X-User-ID header the mobile app
// sends once someone has picked a user on its login screen — there's no
// password or token, since this is a two-person personal app. A request
// without the header passes through unidentified (reads don't need to know
// who's asking, see RequireUser for writes); a header naming a user that
// doesn't exist is rejected so a stale id can't silently attribute data to
// nobody.
func WithUser(users *store.UserStore, next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		raw := r.Header.Get(userIDHeader)
		if raw == "" {
			next.ServeHTTP(w, r)
			return
		}

		id, err := strconv.ParseInt(raw, 10, 64)
		if err != nil {
			http.Error(w, "invalid "+userIDHeader, http.StatusUnauthorized)
			return
		}
		exists, err := users.Exists(r.Context(), id)
		if err != nil {
			http.Error(w, "db error", http.StatusInternalServerError)
			return
		}
		if !exists {
			http.Error(w, "unknown user", http.StatusUnauthorized)
			return
		}

		next.ServeHTTP(w, r.WithContext(context.WithValue(r.Context(), userIDKey{}, id)))
	})
}

// RequireUser guards the routes that create records, so every one of them
// can be stamped with created_by. Handlers behind it can rely on
// currentUserID returning the caller's id.
func RequireUser(next http.HandlerFunc) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		if _, ok := r.Context().Value(userIDKey{}).(int64); !ok {
			http.Error(w, userIDHeader+" header is required", http.StatusUnauthorized)
			return
		}
		next(w, r)
	}
}

// currentUserID returns the caller's user id. It is only meaningful behind
// RequireUser, where the id is guaranteed to be set.
func currentUserID(ctx context.Context) int64 {
	id, _ := ctx.Value(userIDKey{}).(int64)
	return id
}
