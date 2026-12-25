package handler

import (
	"encoding/json"
	"errors"
	"log"
	"net/http"
	"strconv"
	"strings"
	"unicode/utf8"

	"github.com/afahmip/meowth/internal/model"
	"github.com/afahmip/meowth/internal/store"
)

const (
	maxBudgetPlanNameLen  = 120
	maxBudgetPlanNotesLen = 2000
	maxBudgetItemDescLen  = 200
	maxBudgetPlanItems    = 500
)

type BudgetPlanHandler struct {
	store *store.BudgetPlanStore
}

func NewBudgetPlanHandler(s *store.BudgetPlanStore) *BudgetPlanHandler {
	return &BudgetPlanHandler{store: s}
}

// cleanBudgetPlanInput trims and checks what a client sent for a plan. Unlike
// the loosely-validated receipt fields, this is typed in by the user, so a
// bad value is rejected with a message instead of silently dropped.
func cleanBudgetPlanInput(in *model.BudgetPlanInput) error {
	in.Name = strings.TrimSpace(in.Name)
	if in.Name == "" {
		return errors.New("name is required")
	}
	if utf8.RuneCountInString(in.Name) > maxBudgetPlanNameLen {
		return errors.New("name is too long")
	}

	in.Notes = strings.TrimSpace(in.Notes)
	if utf8.RuneCountInString(in.Notes) > maxBudgetPlanNotesLen {
		return errors.New("notes are too long")
	}

	in.Currency = strings.ToUpper(strings.TrimSpace(in.Currency))
	if !currencyCode.MatchString(in.Currency) {
		return errors.New("currency must be a 3-letter code")
	}

	if len(in.Items) > maxBudgetPlanItems {
		return errors.New("too many items")
	}
	for i := range in.Items {
		it := &in.Items[i]
		it.Description = strings.TrimSpace(it.Description)
		switch {
		case it.Description == "":
			return errors.New("every item needs a description")
		case utf8.RuneCountInString(it.Description) > maxBudgetItemDescLen:
			return errors.New("an item description is too long")
		case it.Amount < 0:
			return errors.New("item prices can't be negative")
		case it.Quantity < 0:
			return errors.New("item quantities can't be negative")
		}
	}
	if in.Items == nil {
		in.Items = []model.BudgetPlanItemInput{}
	}
	return nil
}

func parsePlanID(w http.ResponseWriter, r *http.Request) (int64, bool) {
	id, err := strconv.ParseInt(r.PathValue("id"), 10, 64)
	if err != nil {
		http.Error(w, "invalid id", http.StatusBadRequest)
		return 0, false
	}
	return id, true
}

func (h *BudgetPlanHandler) List(w http.ResponseWriter, r *http.Request) {
	plans, err := h.store.List(r.Context())
	if err != nil {
		log.Printf("list budget plans error: %v", err)
		http.Error(w, "db error", http.StatusInternalServerError)
		return
	}
	w.Header().Set("Content-Type", "application/json")
	json.NewEncoder(w).Encode(plans)
}

func (h *BudgetPlanHandler) Get(w http.ResponseWriter, r *http.Request) {
	id, ok := parsePlanID(w, r)
	if !ok {
		return
	}
	plan, err := h.store.Get(r.Context(), id)
	if err != nil {
		log.Printf("get budget plan error: %v", err)
		http.Error(w, "db error", http.StatusInternalServerError)
		return
	}
	if plan == nil {
		http.Error(w, "not found", http.StatusNotFound)
		return
	}
	w.Header().Set("Content-Type", "application/json")
	json.NewEncoder(w).Encode(plan)
}

func (h *BudgetPlanHandler) Create(w http.ResponseWriter, r *http.Request) {
	var input model.BudgetPlanInput
	if err := json.NewDecoder(r.Body).Decode(&input); err != nil {
		http.Error(w, "invalid body", http.StatusBadRequest)
		return
	}
	if err := cleanBudgetPlanInput(&input); err != nil {
		http.Error(w, err.Error(), http.StatusBadRequest)
		return
	}

	id, err := h.store.Create(r.Context(), input, currentUserID(r.Context()))
	if errors.Is(err, store.ErrUnknownCategory) {
		http.Error(w, err.Error(), http.StatusBadRequest)
		return
	}
	if err != nil {
		log.Printf("create budget plan error: %v", err)
		http.Error(w, "db error", http.StatusInternalServerError)
		return
	}
	w.Header().Set("Content-Type", "application/json")
	w.WriteHeader(http.StatusCreated)
	json.NewEncoder(w).Encode(map[string]any{"id": id})
}

// Update replaces the plan with what the client sends, items included — an
// item left out of the request is removed from the plan.
func (h *BudgetPlanHandler) Update(w http.ResponseWriter, r *http.Request) {
	id, ok := parsePlanID(w, r)
	if !ok {
		return
	}
	var input model.BudgetPlanInput
	if err := json.NewDecoder(r.Body).Decode(&input); err != nil {
		http.Error(w, "invalid body", http.StatusBadRequest)
		return
	}
	if err := cleanBudgetPlanInput(&input); err != nil {
		http.Error(w, err.Error(), http.StatusBadRequest)
		return
	}

	found, err := h.store.Update(r.Context(), id, input)
	if errors.Is(err, store.ErrUnknownCategory) {
		http.Error(w, err.Error(), http.StatusBadRequest)
		return
	}
	if err != nil {
		log.Printf("update budget plan error: %v", err)
		http.Error(w, "db error", http.StatusInternalServerError)
		return
	}
	if !found {
		http.Error(w, "not found", http.StatusNotFound)
		return
	}
	w.WriteHeader(http.StatusNoContent)
}

func (h *BudgetPlanHandler) Delete(w http.ResponseWriter, r *http.Request) {
	id, ok := parsePlanID(w, r)
	if !ok {
		return
	}
	found, err := h.store.Delete(r.Context(), id)
	if err != nil {
		log.Printf("delete budget plan error: %v", err)
		http.Error(w, "db error", http.StatusInternalServerError)
		return
	}
	if !found {
		http.Error(w, "not found", http.StatusNotFound)
		return
	}
	w.WriteHeader(http.StatusNoContent)
}
