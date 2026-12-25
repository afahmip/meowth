package handler

import (
	"bytes"
	"context"
	"database/sql"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"

	"github.com/afahmip/meowth/internal/store"
)

// foodCategory is the one category every fixture starts with (a fresh
// database numbers its first category 1).
const foodCategory = 1

type planFixture struct {
	t      *testing.T
	db     *sql.DB
	server http.Handler
}

func newPlanFixture(t *testing.T) *planFixture {
	t.Helper()
	db := openTestDB(t)
	h := NewBudgetPlanHandler(store.NewBudgetPlanStore(db))

	mux := http.NewServeMux()
	mux.HandleFunc("GET /budget-plans", h.List)
	mux.HandleFunc("GET /budget-plans/{id}", h.Get)
	mux.HandleFunc("POST /budget-plans", RequireUser(h.Create))
	mux.HandleFunc("PUT /budget-plans/{id}", h.Update)
	mux.HandleFunc("DELETE /budget-plans/{id}", h.Delete)
	if id, err := store.NewCategoryStore(db).Create(context.Background(), "Food", "🍜"); err != nil || id != foodCategory {
		t.Fatalf("seed category: id %d, err %v", id, err)
	}
	return &planFixture{t: t, db: db, server: WithUser(store.NewUserStore(db), mux)}
}

// call sends a request as user 1 (Fahmi) — pass user "" to send no identity —
// and returns the status and decoded JSON body (nil when there isn't one).
func (f *planFixture) call(method, path string, body any, user string) (int, any) {
	f.t.Helper()
	var reader *bytes.Reader
	switch b := body.(type) {
	case nil:
		reader = bytes.NewReader(nil)
	case string:
		reader = bytes.NewReader([]byte(b))
	default:
		raw, err := json.Marshal(b)
		if err != nil {
			f.t.Fatal(err)
		}
		reader = bytes.NewReader(raw)
	}
	req := httptest.NewRequest(method, path, reader)
	req.Header.Set("Content-Type", "application/json")
	if user != "" {
		req.Header.Set("X-User-ID", user)
	}
	rec := httptest.NewRecorder()
	f.server.ServeHTTP(rec, req)

	var out any
	json.Unmarshal(rec.Body.Bytes(), &out)
	return rec.Code, out
}

func (f *planFixture) create(body any) int {
	f.t.Helper()
	code, out := f.call("POST", "/budget-plans", body, "1")
	if code != http.StatusCreated {
		f.t.Fatalf("create: status %d, body %v", code, out)
	}
	return int(out.(map[string]any)["id"].(float64))
}

func (f *planFixture) get(id int) map[string]any {
	f.t.Helper()
	code, out := f.call("GET", "/budget-plans/"+itoa(int64(id)), nil, "")
	if code != http.StatusOK {
		f.t.Fatalf("get %d: status %d", id, code)
	}
	return out.(map[string]any)
}

func (f *planFixture) count(query string, args ...any) int {
	f.t.Helper()
	var n int
	if err := f.db.QueryRow(query, args...).Scan(&n); err != nil {
		f.t.Fatal(err)
	}
	return n
}

func itemDescriptions(plan map[string]any) []string {
	var out []string
	for _, it := range plan["items"].([]any) {
		out = append(out, it.(map[string]any)["description"].(string))
	}
	return out
}

var japanTrip = map[string]any{
	"name":     "  Trip to Japan ",
	"notes":    " Two weeks in spring ",
	"currency": "jpy",
	"items": []map[string]any{
		{"description": "Flights", "amount": 85000.5, "quantity": 2},
		{"description": "Ramen", "amount": 0.1, "quantity": 3, "category_id": foodCategory},
		{"description": "Souvenirs", "amount": 0.2},
	},
}

func TestBudgetPlanCreateAndGet(t *testing.T) {
	f := newPlanFixture(t)
	id := f.create(japanTrip)

	plan := f.get(id)
	if plan["name"] != "Trip to Japan" || plan["notes"] != "Two weeks in spring" {
		t.Errorf("name/notes should be trimmed, got %q / %q", plan["name"], plan["notes"])
	}
	if plan["currency"] != "JPY" {
		t.Errorf("currency = %v, want JPY", plan["currency"])
	}
	if plan["created_by_name"] != "Fahmi" {
		t.Errorf("created_by_name = %v, want Fahmi", plan["created_by_name"])
	}

	// Items come back in the order they were entered, with line totals.
	if got := strings.Join(itemDescriptions(plan), ","); got != "Flights,Ramen,Souvenirs" {
		t.Errorf("items = %s", got)
	}
	items := plan["items"].([]any)
	flights := items[0].(map[string]any)
	if flights["total"].(float64) != 170001 {
		t.Errorf("flights total = %v, want 170001", flights["total"])
	}
	ramen := items[1].(map[string]any)
	if ramen["category_id"].(float64) != foodCategory || ramen["total"].(float64) != 0.3 {
		t.Errorf("ramen = %v, want the category and total 0.3 (no float noise)", ramen)
	}
	souvenirs := items[2].(map[string]any)
	if souvenirs["quantity"].(float64) != 1 || souvenirs["category_id"] != nil {
		t.Errorf("souvenirs = %v, want quantity defaulted to 1 and no category", souvenirs)
	}
	if plan["total"].(float64) != 170001.5 || plan["item_count"].(float64) != 3 {
		t.Errorf("total/item_count = %v / %v, want 170001.5 / 3", plan["total"], plan["item_count"])
	}
}

func TestBudgetPlanWithoutItems(t *testing.T) {
	f := newPlanFixture(t)
	id := f.create(map[string]any{"name": "Someday", "currency": "AED"})

	plan := f.get(id)
	items, ok := plan["items"].([]any)
	if !ok || len(items) != 0 {
		t.Errorf("items = %v, want an empty list", plan["items"])
	}
	if plan["total"].(float64) != 0 || plan["item_count"].(float64) != 0 {
		t.Errorf("total/item_count = %v / %v, want 0 / 0", plan["total"], plan["item_count"])
	}
}

func TestBudgetPlanList(t *testing.T) {
	f := newPlanFixture(t)
	japan := f.create(japanTrip)
	f.create(map[string]any{"name": "Groceries", "currency": "AED", "items": []map[string]any{
		{"description": "Rice", "amount": 12.5, "quantity": 2},
	}})
	// Pretend the Japan plan was touched most recently.
	f.db.Exec(`UPDATE budget_plans SET updated_at = '2000-01-01 00:00:00' WHERE id != ?`, japan)

	code, out := f.call("GET", "/budget-plans", nil, "")
	if code != http.StatusOK {
		t.Fatalf("status = %d", code)
	}
	plans := out.([]any)
	if len(plans) != 2 {
		t.Fatalf("plans = %v", plans)
	}
	first, second := plans[0].(map[string]any), plans[1].(map[string]any)
	if first["name"] != "Trip to Japan" || second["name"] != "Groceries" {
		t.Errorf("order = %v, %v — most recently changed should come first", first["name"], second["name"])
	}
	if first["total"].(float64) != 170001.5 || first["item_count"].(float64) != 3 {
		t.Errorf("japan summary = %v", first)
	}
	if second["total"].(float64) != 25 || second["item_count"].(float64) != 1 {
		t.Errorf("groceries summary = %v", second)
	}
	if _, hasItems := first["items"]; hasItems {
		t.Errorf("the list shouldn't carry every plan's items")
	}
}

func TestBudgetPlanListIsEmptyArray(t *testing.T) {
	f := newPlanFixture(t)
	code, out := f.call("GET", "/budget-plans", nil, "")
	if arr, ok := out.([]any); code != http.StatusOK || !ok || len(arr) != 0 {
		t.Errorf("status %d, body %v — want 200 and []", code, out)
	}
}

func TestBudgetPlanUpdateReplacesEverything(t *testing.T) {
	f := newPlanFixture(t)
	id := f.create(japanTrip)

	code, out := f.call("PUT", "/budget-plans/"+itoa(int64(id)), map[string]any{
		"name":     "Japan, take two",
		"notes":    "",
		"currency": "AED",
		"items": []map[string]any{
			{"description": "Hotel", "amount": 400, "quantity": 5},
			{"description": "Flights", "amount": 3000, "quantity": 2},
		},
	}, "")
	if code != http.StatusNoContent {
		t.Fatalf("status = %d, body %v", code, out)
	}

	plan := f.get(id)
	if plan["name"] != "Japan, take two" || plan["notes"] != "" || plan["currency"] != "AED" {
		t.Errorf("plan = %v", plan)
	}
	if got := strings.Join(itemDescriptions(plan), ","); got != "Hotel,Flights" {
		t.Errorf("items = %s, want the old ones gone", got)
	}
	if plan["total"].(float64) != 8000 {
		t.Errorf("total = %v, want 8000", plan["total"])
	}
	// The creator doesn't change when someone else edits.
	if plan["created_by_name"] != "Fahmi" {
		t.Errorf("created_by_name = %v", plan["created_by_name"])
	}

	// Replaced items are kept, soft-deleted, not destroyed.
	if got := f.count(`SELECT COUNT(*) FROM budget_plan_items WHERE plan_id = ? AND deleted_at IS NOT NULL`, id); got != 3 {
		t.Errorf("soft-deleted items = %d, want 3", got)
	}
}

func TestBudgetPlanUpdateCanClearItems(t *testing.T) {
	f := newPlanFixture(t)
	id := f.create(japanTrip)

	code, _ := f.call("PUT", "/budget-plans/"+itoa(int64(id)), map[string]any{
		"name": "Japan", "currency": "JPY", "items": []map[string]any{},
	}, "")
	if code != http.StatusNoContent {
		t.Fatalf("status = %d", code)
	}
	if plan := f.get(id); len(plan["items"].([]any)) != 0 || plan["total"].(float64) != 0 {
		t.Errorf("plan = %v, want no items", plan)
	}
}

func TestBudgetPlanDelete(t *testing.T) {
	f := newPlanFixture(t)
	id := f.create(japanTrip)
	keep := f.create(map[string]any{"name": "Keep me", "currency": "AED"})
	path := "/budget-plans/" + itoa(int64(id))

	if code, _ := f.call("DELETE", path, nil, ""); code != http.StatusNoContent {
		t.Fatalf("delete status = %d", code)
	}
	if code, _ := f.call("GET", path, nil, ""); code != http.StatusNotFound {
		t.Errorf("get after delete = %d, want 404", code)
	}
	if code, _ := f.call("DELETE", path, nil, ""); code != http.StatusNotFound {
		t.Errorf("second delete = %d, want 404", code)
	}
	if code, _ := f.call("PUT", path, japanTrip, ""); code != http.StatusNotFound {
		t.Errorf("update after delete = %d, want 404", code)
	}

	_, out := f.call("GET", "/budget-plans", nil, "")
	plans := out.([]any)
	if len(plans) != 1 || int(plans[0].(map[string]any)["id"].(float64)) != keep {
		t.Errorf("list = %v, want only the other plan", plans)
	}
	// Soft delete: rows stay, marked.
	if got := f.count(`SELECT COUNT(*) FROM budget_plan_items WHERE plan_id = ? AND deleted_at IS NOT NULL`, id); got != 3 {
		t.Errorf("soft-deleted items = %d, want 3", got)
	}
}

func TestBudgetPlanUnknownAndInvalidIDs(t *testing.T) {
	f := newPlanFixture(t)
	for _, tc := range []struct {
		method, path string
		want         int
	}{
		{"GET", "/budget-plans/999", http.StatusNotFound},
		{"PUT", "/budget-plans/999", http.StatusNotFound},
		{"DELETE", "/budget-plans/999", http.StatusNotFound},
		{"GET", "/budget-plans/abc", http.StatusBadRequest},
		{"PUT", "/budget-plans/abc", http.StatusBadRequest},
		{"DELETE", "/budget-plans/abc", http.StatusBadRequest},
	} {
		if code, _ := f.call(tc.method, tc.path, japanTrip, ""); code != tc.want {
			t.Errorf("%s %s = %d, want %d", tc.method, tc.path, code, tc.want)
		}
	}
}

func TestBudgetPlanRejectsBadInput(t *testing.T) {
	f := newPlanFixture(t)
	id := f.create(japanTrip)

	item := func(m map[string]any) []map[string]any { return []map[string]any{m} }
	tooLong := strings.Repeat("x", 121)

	for name, body := range map[string]any{
		"no name":           map[string]any{"name": "  ", "currency": "AED"},
		"name too long":     map[string]any{"name": tooLong, "currency": "AED"},
		"no currency":       map[string]any{"name": "A"},
		"bad currency":      map[string]any{"name": "A", "currency": "euro"},
		"blank description": map[string]any{"name": "A", "currency": "AED", "items": item(map[string]any{"description": " ", "amount": 1})},
		"negative price":    map[string]any{"name": "A", "currency": "AED", "items": item(map[string]any{"description": "x", "amount": -1})},
		"negative quantity": map[string]any{"name": "A", "currency": "AED", "items": item(map[string]any{"description": "x", "amount": 1, "quantity": -2})},
		"unknown category":  map[string]any{"name": "A", "currency": "AED", "items": item(map[string]any{"description": "x", "amount": 1, "category_id": 999})},
		"long item":         map[string]any{"name": "A", "currency": "AED", "items": item(map[string]any{"description": strings.Repeat("y", 201), "amount": 1})},
		"not json":          "{nope",
		"price as a string": `{"name":"A","currency":"AED","items":[{"description":"x","amount":"12"}]}`,
		"notes too long":    map[string]any{"name": "A", "currency": "AED", "notes": strings.Repeat("n", 2001)},
	} {
		if code, _ := f.call("POST", "/budget-plans", body, "1"); code != http.StatusBadRequest {
			t.Errorf("create with %s = %d, want 400", name, code)
		}
		if code, _ := f.call("PUT", "/budget-plans/"+itoa(int64(id)), body, ""); code != http.StatusBadRequest {
			t.Errorf("update with %s = %d, want 400", name, code)
		}
	}

	// None of that stored or changed anything.
	if got := f.count(`SELECT COUNT(*) FROM budget_plans`); got != 1 {
		t.Errorf("plans stored = %d, want just the original", got)
	}
	if plan := f.get(id); plan["name"] != "Trip to Japan" || len(plan["items"].([]any)) != 3 {
		t.Errorf("the original plan changed: %v", plan)
	}
}

func TestBudgetPlanCreateNeedsAKnownUser(t *testing.T) {
	f := newPlanFixture(t)
	if code, _ := f.call("POST", "/budget-plans", japanTrip, ""); code != http.StatusUnauthorized {
		t.Errorf("no user = %d, want 401", code)
	}
	if code, _ := f.call("POST", "/budget-plans", japanTrip, "999"); code != http.StatusUnauthorized {
		t.Errorf("unknown user = %d, want 401", code)
	}
	if got := f.count(`SELECT COUNT(*) FROM budget_plans`); got != 0 {
		t.Errorf("plans stored = %d, want 0", got)
	}
}

func TestBudgetPlanIsSharedBetweenUsers(t *testing.T) {
	f := newPlanFixture(t)
	code, out := f.call("POST", "/budget-plans", map[string]any{"name": "Salsa's plan", "currency": "USD"}, "2")
	if code != http.StatusCreated {
		t.Fatalf("status = %d", code)
	}
	id := int(out.(map[string]any)["id"].(float64))

	// Anyone can read it, and it says who made it.
	if plan := f.get(id); plan["created_by_name"] != "Salsa" {
		t.Errorf("created_by_name = %v, want Salsa", plan["created_by_name"])
	}
}
