package handler

import (
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"net/url"
	"reflect"
	"sort"
	"testing"

	"github.com/afahmip/meowth/internal/model"
	"github.com/afahmip/meowth/internal/store"
)

func TestTransactionSearch(t *testing.T) {
	db := openTestDB(t)
	exec := func(query string, args ...any) {
		t.Helper()
		if _, err := db.Exec(query, args...); err != nil {
			t.Fatal(err)
		}
	}
	for _, tx := range []struct {
		id       int
		merchant string
		amount   float64
	}{
		{1, "Carrefour", 45},
		{2, "Spinneys", 45.5},
		{3, "Talabat", 45.99},
		{4, "Ikea", 46},
		{5, "Noon", 145},
		{6, "Emirates", 1500},
		{7, "Cafe 45", 12},
		{8, "Salon", 45.7},
		{9, "Airport", 50},
		{10, "Deleted", 45},
	} {
		exec(`INSERT INTO transactions (id, source, merchant, amount, currency, transaction_date, type)
		      VALUES (?, 'manual', ?, ?, 'AED', '2026-12-01', 'expense')`, tx.id, tx.merchant, tx.amount)
	}
	exec(`UPDATE transactions SET deleted_at = datetime('now') WHERE id = 10`)
	// A line item's price isn't a transaction amount.
	exec(`INSERT INTO transaction_items (transaction_id, description, amount) VALUES (6, 'Seat 22', 45)`)
	// Airport's total is also known in another currency, and once was in a
	// second one that has since been removed.
	exec(`INSERT INTO transaction_amounts (transaction_id, currency, amount) VALUES (9, 'USD', 13.61)`)
	exec(`INSERT INTO transaction_amounts (transaction_id, currency, amount, deleted_at)
	      VALUES (9, 'SGD', 18.25, datetime('now'))`)

	h := NewTransactionHandler(store.NewTransactionStore(db), store.NewAccountStore(db))
	search := func(q string) []int64 {
		t.Helper()
		rec := httptest.NewRecorder()
		h.List(rec, httptest.NewRequest(http.MethodGet, "/transactions?q="+url.QueryEscape(q), nil))
		if rec.Code != http.StatusOK {
			t.Fatalf("q=%q: status %d: %s", q, rec.Code, rec.Body)
		}
		var page model.TransactionPage
		if err := json.Unmarshal(rec.Body.Bytes(), &page); err != nil {
			t.Fatal(err)
		}
		ids := []int64{}
		for _, tx := range page.Items {
			ids = append(ids, tx.ID)
		}
		sort.Slice(ids, func(i, j int) bool { return ids[i] < ids[j] })
		return ids
	}

	for _, tc := range []struct {
		q    string
		want []int64
	}{
		// A number finds that exact total, and still matches text.
		{"45", []int64{1, 7}},
		{"45.", []int64{1}}, // "Cafe 45" has no "45."
		{"45.00", []int64{1}},
		{"45.5", []int64{2}},
		{"45.50", []int64{2}},
		{"45.6", []int64{}},
		{"45.7", []int64{8}},
		{"45.99", []int64{3}},
		{"1500", []int64{6}},
		{"1,500", []int64{6}},
		// Either the transaction's own total or one in another currency.
		{"50", []int64{9}},
		{"13.61", []int64{9}},
		{"13", []int64{}},
		{"18.25", []int64{}},
		{"999", []int64{}},
		// Not numbers: text only.
		{"ikea", []int64{4}},
		{"seat 22", []int64{6}},
		{"AED 45", []int64{}},
		{"-45", []int64{}},
		{"4e1", []int64{}},
	} {
		if got := search(tc.q); !reflect.DeepEqual(got, tc.want) {
			t.Errorf("q=%q: got %v, want %v", tc.q, got, tc.want)
		}
	}
}
