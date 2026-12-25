package handler

import (
	"bytes"
	"context"
	"database/sql"
	"encoding/json"
	"io"
	"mime/multipart"
	"net/http"
	"net/http/httptest"
	"path/filepath"
	"sync/atomic"
	"testing"

	"github.com/afahmip/meowth/internal/migrate"
	"github.com/afahmip/meowth/internal/model"
	"github.com/afahmip/meowth/internal/store"
	_ "modernc.org/sqlite"
)

// uploadFixture is a real (temporary) database behind the real handler and
// auth middleware, with Claude replaced by a fake Messages API.
type uploadFixture struct {
	t          *testing.T
	db         *sql.DB
	server     http.Handler
	claudeHits atomic.Int32
	txnID      int64
}

// claudeReply is what the fake Messages API answers: a 200 carrying text, or
// (when status isn't 200) an API error.
type claudeReply struct {
	status int
	text   string
}

func newUploadFixture(t *testing.T, reply claudeReply) *uploadFixture {
	t.Helper()
	f := &uploadFixture{t: t}

	db, err := sql.Open("sqlite", filepath.Join(t.TempDir(), "test.db"))
	if err != nil {
		t.Fatal(err)
	}
	db.SetMaxOpenConns(1)
	t.Cleanup(func() { db.Close() })
	migrate.Run(db)
	f.db = db

	claude := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		f.claudeHits.Add(1)
		io.Copy(io.Discard, r.Body)
		w.Header().Set("Content-Type", "application/json")
		if reply.status != http.StatusOK {
			w.WriteHeader(reply.status)
			io.WriteString(w, `{"type":"error","error":{"type":"invalid_request_error","message":"nope"}}`)
			return
		}
		textJSON, _ := json.Marshal(reply.text)
		io.WriteString(w, `{"id":"msg_1","type":"message","role":"assistant","model":"claude-sonnet-5",`+
			`"content":[{"type":"text","text":`+string(textJSON)+`}],`+
			`"stop_reason":"end_turn","usage":{"input_tokens":1,"output_tokens":1}}`)
	}))
	t.Cleanup(claude.Close)
	t.Setenv("ANTHROPIC_BASE_URL", claude.URL)
	t.Setenv("ANTHROPIC_API_KEY", "test-key")

	h := NewReceiptHandler(store.NewReceiptImageStore(db), store.NewCategoryStore(db), store.NewReceiptJobStore(db))
	mux := http.NewServeMux()
	mux.HandleFunc("POST /transactions/{id}/receipt", RequireUser(h.UploadForTransaction))
	f.server = WithUser(store.NewUserStore(db), mux)

	merchant := "Cafe"
	f.txnID, err = store.NewTransactionStore(db).Create(context.Background(), model.TransactionInput{
		Source: "manual", Merchant: &merchant, Amount: 42.5, Currency: "AED", Type: "expense",
		SpendingType: "one_time", ImportanceLevel: 3,
	}, 1)
	if err != nil {
		t.Fatal(err)
	}
	return f
}

// upload posts a receipt for the given transaction id and returns the status
// and decoded JSON body.
func (f *uploadFixture) upload(txnID, filename string, content []byte, fields map[string]string) (int, map[string]any) {
	f.t.Helper()
	var body bytes.Buffer
	mw := multipart.NewWriter(&body)
	part, _ := mw.CreateFormFile("image", filename)
	part.Write(content)
	for k, v := range fields {
		mw.WriteField(k, v)
	}
	mw.Close()

	req := httptest.NewRequest(http.MethodPost, "/transactions/"+txnID+"/receipt", &body)
	req.Header.Set("Content-Type", mw.FormDataContentType())
	req.Header.Set("X-User-ID", "1")
	rec := httptest.NewRecorder()
	f.server.ServeHTTP(rec, req)

	var out map[string]any
	json.Unmarshal(rec.Body.Bytes(), &out)
	return rec.Code, out
}

func (f *uploadFixture) count(query string, args ...any) int {
	f.t.Helper()
	var n int
	if err := f.db.QueryRow(query, args...).Scan(&n); err != nil {
		f.t.Fatal(err)
	}
	return n
}

const receiptJSON = `[{"merchant":"Cafe","amount":42.5,"currency":"AED","transaction_date":"2026-12-01","type":"expense",` +
	`"category_id":999,"items":[` +
	`{"description":"Latte","amount":20,"quantity":2},` +
	`{"description":"Cake","amount":22.5,"quantity":0,"category_id":999}]}]`

var jpegBytes = []byte{0xFF, 0xD8, 0xFF, 0xE0, 'j', 'p', 'e', 'g'}

func TestUploadForTransactionAnalyzesWhenAsked(t *testing.T) {
	f := newUploadFixture(t, claudeReply{status: 200, text: receiptJSON})
	id := itoa(f.txnID)

	code, out := f.upload(id, "receipt.jpg", jpegBytes, map[string]string{"analyze": "true"})

	if code != http.StatusCreated {
		t.Fatalf("status = %d, body %v", code, out)
	}
	txns, _ := out["transactions"].([]any)
	if len(txns) != 1 {
		t.Fatalf("transactions = %v", out["transactions"])
	}
	items := txns[0].(map[string]any)["items"].([]any)
	if len(items) != 2 {
		t.Fatalf("items = %v", items)
	}
	// The usual clean-up applies: a made-up category id is dropped and a
	// missing quantity becomes 1.
	cake := items[1].(map[string]any)
	if _, has := cake["category_id"]; has {
		t.Errorf("unknown category id should be dropped, got %v", cake["category_id"])
	}
	if cake["quantity"].(float64) != 1 {
		t.Errorf("quantity = %v, want 1", cake["quantity"])
	}
	if _, has := out["analysis_error"]; has {
		t.Errorf("unexpected analysis_error %v", out["analysis_error"])
	}

	if got := f.count(`SELECT COUNT(*) FROM receipt_image_transactions WHERE transaction_id = ?`, f.txnID); got != 1 {
		t.Errorf("receipt links to the transaction = %d, want 1", got)
	}
	if got := f.count(`SELECT COUNT(*) FROM analyzed_receipt_images WHERE claude_response LIKE '%Latte%'`); got != 1 {
		t.Errorf("the analysis should be stored on the receipt, rows = %d", got)
	}
}

func TestUploadForTransactionSkipsClaudeByDefault(t *testing.T) {
	f := newUploadFixture(t, claudeReply{status: 200, text: receiptJSON})

	code, out := f.upload(itoa(f.txnID), "receipt.jpg", jpegBytes, nil)

	if code != http.StatusCreated {
		t.Fatalf("status = %d", code)
	}
	if f.claudeHits.Load() != 0 {
		t.Errorf("Claude was called %d times without analyze=true", f.claudeHits.Load())
	}
	if _, has := out["transactions"]; has {
		t.Errorf("a plain attach should not report transactions: %v", out)
	}
	if got := f.count(`SELECT COUNT(*) FROM receipt_image_transactions WHERE transaction_id = ?`, f.txnID); got != 1 {
		t.Errorf("receipt links = %d, want 1", got)
	}
}

func TestUploadForTransactionKeepsTheReceiptWhenAnalysisFails(t *testing.T) {
	f := newUploadFixture(t, claudeReply{status: 400})

	code, out := f.upload(itoa(f.txnID), "receipt.jpg", jpegBytes, map[string]string{"analyze": "true"})

	if code != http.StatusCreated {
		t.Fatalf("status = %d, want 201 even though analysis failed", code)
	}
	if msg, _ := out["analysis_error"].(string); msg == "" {
		t.Errorf("analysis_error missing: %v", out)
	}
	if txns, ok := out["transactions"].([]any); !ok || len(txns) != 0 {
		t.Errorf("transactions should be an empty list, got %v", out["transactions"])
	}
	if got := f.count(`SELECT COUNT(*) FROM receipt_image_transactions WHERE transaction_id = ?`, f.txnID); got != 1 {
		t.Errorf("the receipt should still be attached, links = %d", got)
	}
}

func TestUploadForTransactionAnalyzesPDFs(t *testing.T) {
	f := newUploadFixture(t, claudeReply{status: 200, text: receiptJSON})

	code, out := f.upload(itoa(f.txnID), "invoice.pdf", []byte("%PDF-1.4 body"), map[string]string{"analyze": "true"})

	if code != http.StatusCreated || len(out["transactions"].([]any)) != 1 {
		t.Fatalf("status = %d, body %v", code, out)
	}
	if got := f.count(`SELECT COUNT(*) FROM analyzed_receipt_images WHERE filename LIKE '%.pdf'`); got != 1 {
		t.Errorf("stored filename should end in .pdf, rows = %d", got)
	}
}

func TestUploadForTransactionRejectsUnknownTransaction(t *testing.T) {
	f := newUploadFixture(t, claudeReply{status: 200, text: receiptJSON})

	code, _ := f.upload("9999", "receipt.jpg", jpegBytes, map[string]string{"analyze": "true"})

	if code != http.StatusNotFound {
		t.Errorf("status = %d, want 404", code)
	}
	if f.claudeHits.Load() != 0 {
		t.Errorf("a missing transaction shouldn't cost a Claude call")
	}
	if got := f.count(`SELECT COUNT(*) FROM analyzed_receipt_images`); got != 0 {
		t.Errorf("no receipt should be stored, rows = %d", got)
	}
}

func itoa(n int64) string {
	b, _ := json.Marshal(n)
	return string(b)
}
