package handler

import (
	"encoding/json"
	"net/http"
	"regexp"
	"strings"

	"github.com/afahmip/meowth/internal/model"
	"github.com/afahmip/meowth/internal/store"
)

var currencyCode = regexp.MustCompile(`^[A-Z]{3}$`)

type UserHandler struct {
	store              *store.UserStore
	paymentMethodStore *store.PaymentMethodStore
}

func NewUserHandler(s *store.UserStore, pms *store.PaymentMethodStore) *UserHandler {
	return &UserHandler{store: s, paymentMethodStore: pms}
}

func (h *UserHandler) List(w http.ResponseWriter, r *http.Request) {
	users, err := h.store.List(r.Context())
	if err != nil {
		http.Error(w, "db error", http.StatusInternalServerError)
		return
	}
	w.Header().Set("Content-Type", "application/json")
	json.NewEncoder(w).Encode(users)
}

// Me returns the calling user (see RequireUser), preferences included.
func (h *UserHandler) Me(w http.ResponseWriter, r *http.Request) {
	user, err := h.store.Get(r.Context(), currentUserID(r.Context()))
	if err != nil {
		http.Error(w, "db error", http.StatusInternalServerError)
		return
	}
	if user == nil {
		http.Error(w, "not found", http.StatusNotFound)
		return
	}
	w.Header().Set("Content-Type", "application/json")
	json.NewEncoder(w).Encode(user)
}

// UpdatePreferences replaces the calling user's preferences wholesale, so a
// client always sends both fields and a null clears that preference.
func (h *UserHandler) UpdatePreferences(w http.ResponseWriter, r *http.Request) {
	var prefs model.UserPreferences
	if err := json.NewDecoder(r.Body).Decode(&prefs); err != nil {
		http.Error(w, "invalid json", http.StatusBadRequest)
		return
	}

	if prefs.PreferredCurrency != nil {
		code := strings.ToUpper(strings.TrimSpace(*prefs.PreferredCurrency))
		switch {
		case code == "":
			prefs.PreferredCurrency = nil
		case !currencyCode.MatchString(code):
			http.Error(w, "preferred_currency must be a 3-letter currency code", http.StatusBadRequest)
			return
		default:
			prefs.PreferredCurrency = &code
		}
	}
	if prefs.PreferredPaymentMethodID != nil {
		exists, err := h.paymentMethodStore.Exists(r.Context(), *prefs.PreferredPaymentMethodID)
		if err != nil {
			http.Error(w, "db error", http.StatusInternalServerError)
			return
		}
		if !exists {
			http.Error(w, "preferred_payment_method_id does not match a payment method", http.StatusBadRequest)
			return
		}
	}

	if err := h.store.SetPreferences(r.Context(), currentUserID(r.Context()), prefs); err != nil {
		http.Error(w, "db error", http.StatusInternalServerError)
		return
	}
	h.Me(w, r)
}
