package handler

import (
	"bytes"
	"context"
	"encoding/base64"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"log"
	"math/rand"
	"net/http"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"time"

	"github.com/afahmip/meowth/internal/model"
	"github.com/afahmip/meowth/internal/store"
	"github.com/anthropics/anthropic-sdk-go"
	"golang.org/x/oauth2"
	"golang.org/x/oauth2/google"
	"google.golang.org/api/drive/v3"
	"google.golang.org/api/option"
)

// claudeModel is used for every receipt/email analysis call. Classifying
// spending_type and importance_level (see analyzeReceiptWithClaude) is a
// heavier judgment call than the largely extractive OCR work this prompt
// used to do, so this uses Sonnet rather than Haiku for better consistency.
const claudeModel = anthropic.Model("claude-sonnet-5")

type ReceiptHandler struct {
	store         *store.ReceiptImageStore
	categoryStore *store.CategoryStore
	jobStore      *store.ReceiptJobStore
	jobQueue      chan int64
}

func NewReceiptHandler(s *store.ReceiptImageStore, cs *store.CategoryStore, js *store.ReceiptJobStore) *ReceiptHandler {
	return &ReceiptHandler{
		store:         s,
		categoryStore: cs,
		jobStore:      js,
		jobQueue:      make(chan int64, 100),
	}
}

func (h *ReceiptHandler) Analyze(w http.ResponseWriter, r *http.Request) {
	if err := r.ParseMultipartForm(20 << 20); err != nil {
		http.Error(w, "failed to parse form", http.StatusBadRequest)
		return
	}

	file, header, err := r.FormFile("image")
	if err != nil {
		http.Error(w, "image field required", http.StatusBadRequest)
		return
	}
	defer file.Close()

	imageBytes, err := io.ReadAll(file)
	if err != nil {
		http.Error(w, "failed to read image", http.StatusInternalServerError)
		return
	}

	ext, mediaType, err := receiptFileType(header.Filename, imageBytes)
	if err != nil {
		http.Error(w, err.Error(), http.StatusBadRequest)
		return
	}

	categories, err := h.categoryStore.List(r.Context())
	if err != nil {
		log.Printf("list categories error: %v", err)
		http.Error(w, "db error", http.StatusInternalServerError)
		return
	}
	validCategoryIDs := make(map[int64]bool, len(categories))
	for _, c := range categories {
		validCategoryIDs[c.ID] = true
	}

	claudeResponse, err := analyzeReceiptWithClaude(r.Context(), imageBytes, mediaType, categories)
	if err != nil {
		log.Printf("claude analysis error: %v", err)
		http.Error(w, "failed to analyze receipt: "+claudeErrorMessage(err), http.StatusBadGateway)
		return
	}

	var txns []model.ReceiptTransaction
	if err := json.Unmarshal([]byte(claudeResponse), &txns); err != nil {
		log.Printf("claude response unmarshal error: %v (response: %s)", err, claudeResponse)
		http.Error(w, "claude returned a response that could not be parsed as JSON", http.StatusBadGateway)
		return
	}
	for i := range txns {
		sanitizeReceiptTransaction(&txns[i], validCategoryIDs)
	}

	// Use first transaction for filename generation
	var firstDate, firstMerchant string
	if len(txns) > 0 {
		firstDate = txns[0].TransactionDate
		firstMerchant = txns[0].Merchant
	}
	filename := generateFilename(firstDate, firstMerchant, ext)
	userID := currentUserID(r.Context())
	receiptID, err := h.store.Create(r.Context(), filename, minifyJSON(claudeResponse), &userID)
	if err != nil {
		log.Printf("db insert error: %v", err)
		http.Error(w, "db error", http.StatusInternalServerError)
		return
	}

	go h.uploadToDrive(receiptID, filename, imageBytes, mediaType)

	w.Header().Set("Content-Type", "application/json")
	w.WriteHeader(http.StatusCreated)
	json.NewEncoder(w).Encode(map[string]any{
		"id":           receiptID,
		"transactions": txns,
	})
}

// sanitizeReceiptTransaction defends against a malformed or creative Claude
// response the same way for every field it's asked to classify: a
// category_id naming a stale or hallucinated id is dropped, an
// importance_level outside 1-5 is clamped, a spending_type outside the
// two known values falls back to "one_time", and other_amounts is cleaned up
// (see sanitizeOtherAmounts) — never trust the model's output to already
// satisfy the schema it was asked for.
func sanitizeReceiptTransaction(t *model.ReceiptTransaction, validCategoryIDs map[int64]bool) {
	t.OtherAmounts = sanitizeOtherAmounts(t.OtherAmounts, t.Currency)
	if t.CategoryID != nil && !validCategoryIDs[*t.CategoryID] {
		t.CategoryID = nil
	}
	if t.SpendingType != "one_time" && t.SpendingType != "living_cost" {
		t.SpendingType = "one_time"
	}
	if t.ImportanceLevel == 0 {
		t.ImportanceLevel = 3
	}
	t.ImportanceLevel = clampImportance(t.ImportanceLevel)
	for j := range t.Items {
		if t.Items[j].Quantity <= 0 {
			t.Items[j].Quantity = 1
		}
		if t.Items[j].CategoryID != nil && !validCategoryIDs[*t.Items[j].CategoryID] {
			t.Items[j].CategoryID = nil
		}
	}
}

func (h *ReceiptHandler) List(w http.ResponseWriter, r *http.Request) {
	items, err := h.store.List(r.Context())
	if err != nil {
		log.Printf("list receipt images error: %v", err)
		http.Error(w, "db error", http.StatusInternalServerError)
		return
	}
	if items == nil {
		items = []model.AnalyzedReceiptImage{}
	}
	w.Header().Set("Content-Type", "application/json")
	json.NewEncoder(w).Encode(items)
}

func (h *ReceiptHandler) AssignTransaction(w http.ResponseWriter, r *http.Request) {
	var input struct {
		TransactionID int64 `json:"transaction_id"`
	}
	if err := json.NewDecoder(r.Body).Decode(&input); err != nil || input.TransactionID == 0 {
		http.Error(w, "transaction_id is required", http.StatusBadRequest)
		return
	}

	if err := h.store.AssignTransaction(r.Context(), mustParseID(r.PathValue("id")), input.TransactionID); err != nil {
		log.Printf("assign transaction error: %v", err)
		http.Error(w, "db error", http.StatusInternalServerError)
		return
	}

	w.WriteHeader(http.StatusNoContent)
}

// UploadForTransaction attaches a receipt (photo or PDF) directly to an
// existing transaction. By default it skips Claude extraction entirely since
// the transaction's fields are already known (the user is editing them by
// hand), so all it needs to do is store the file and upload it to Drive.
//
// With the form field analyze=true it also reads the receipt, so a client can
// offer to fill in the transaction's items from it: the response then carries
// "transactions" (every purchase found on the receipt, same shape as
// Analyze). The receipt is attached either way — if reading it fails, the
// response says why in "analysis_error" instead of failing the whole upload,
// so the user doesn't lose the attachment to a flaky analysis.
func (h *ReceiptHandler) UploadForTransaction(w http.ResponseWriter, r *http.Request) {
	txnID, err := strconv.ParseInt(r.PathValue("id"), 10, 64)
	if err != nil {
		http.Error(w, "invalid transaction id", http.StatusBadRequest)
		return
	}

	if err := r.ParseMultipartForm(20 << 20); err != nil {
		http.Error(w, "failed to parse form", http.StatusBadRequest)
		return
	}
	file, header, err := r.FormFile("image")
	if err != nil {
		http.Error(w, "image field required", http.StatusBadRequest)
		return
	}
	defer file.Close()

	imageBytes, err := io.ReadAll(file)
	if err != nil {
		http.Error(w, "failed to read image", http.StatusInternalServerError)
		return
	}

	ext, mediaType, err := receiptFileType(header.Filename, imageBytes)
	if err != nil {
		http.Error(w, err.Error(), http.StatusBadRequest)
		return
	}

	// Checked up front so a bad id doesn't cost a Claude call (or leave a
	// receipt linked to nothing).
	exists, err := h.store.TransactionExists(r.Context(), txnID)
	if err != nil {
		log.Printf("check transaction error: %v", err)
		http.Error(w, "db error", http.StatusInternalServerError)
		return
	}
	if !exists {
		http.Error(w, "transaction not found", http.StatusNotFound)
		return
	}

	analyze := r.FormValue("analyze") == "true"
	claudeResponse := "[]"
	txns := []model.ReceiptTransaction{}
	var analysisError string
	if analyze {
		claudeResponse, txns, analysisError = h.analyzeUpload(r.Context(), imageBytes, mediaType)
	}

	var firstDate, firstMerchant string
	if len(txns) > 0 {
		firstDate = txns[0].TransactionDate
		firstMerchant = txns[0].Merchant
	}
	filename := generateFilename(firstDate, firstMerchant, ext)

	userID := currentUserID(r.Context())
	receiptID, err := h.store.Create(r.Context(), filename, minifyJSON(claudeResponse), &userID)
	if err != nil {
		log.Printf("db insert error: %v", err)
		http.Error(w, "db error", http.StatusInternalServerError)
		return
	}
	if err := h.store.AssignTransaction(r.Context(), receiptID, txnID); err != nil {
		log.Printf("assign transaction error: %v", err)
		http.Error(w, "db error", http.StatusInternalServerError)
		return
	}

	go h.uploadToDrive(receiptID, filename, imageBytes, mediaType)

	resp := map[string]any{"id": receiptID}
	if analyze {
		resp["transactions"] = txns
		if analysisError != "" {
			resp["analysis_error"] = analysisError
		}
	}
	w.Header().Set("Content-Type", "application/json")
	w.WriteHeader(http.StatusCreated)
	json.NewEncoder(w).Encode(resp)
}

// analyzeUpload reads a receipt with Claude for callers that can carry on
// without the result. It returns the raw JSON Claude produced (kept on the
// receipt row), the cleaned-up transactions, and — when anything went wrong —
// a message that's safe to show the client, in which case the other two are
// empty. The details are logged here.
func (h *ReceiptHandler) analyzeUpload(ctx context.Context, data []byte, mediaType string) (string, []model.ReceiptTransaction, string) {
	categories, err := h.categoryStore.List(ctx)
	if err != nil {
		log.Printf("analyze upload: list categories error: %v", err)
		return "[]", []model.ReceiptTransaction{}, "could not load categories"
	}
	validCategoryIDs := make(map[int64]bool, len(categories))
	for _, c := range categories {
		validCategoryIDs[c.ID] = true
	}

	claudeResponse, err := analyzeReceiptWithClaude(ctx, data, mediaType, categories)
	if err != nil {
		log.Printf("analyze upload: claude analysis error: %v", err)
		return "[]", []model.ReceiptTransaction{}, claudeErrorMessage(err)
	}

	var txns []model.ReceiptTransaction
	if err := json.Unmarshal([]byte(claudeResponse), &txns); err != nil {
		log.Printf("analyze upload: claude response unmarshal error: %v (response: %s)", err, claudeResponse)
		return "[]", []model.ReceiptTransaction{}, "claude returned a response that could not be parsed as JSON"
	}
	if txns == nil {
		txns = []model.ReceiptTransaction{}
	}
	for i := range txns {
		sanitizeReceiptTransaction(&txns[i], validCategoryIDs)
	}
	return claudeResponse, txns, ""
}

func (h *ReceiptHandler) Discard(w http.ResponseWriter, r *http.Request) {
	found, err := h.store.Delete(r.Context(), mustParseID(r.PathValue("id")))
	if err != nil {
		log.Printf("discard receipt image error: %v", err)
		http.Error(w, "db error", http.StatusInternalServerError)
		return
	}
	if !found {
		http.Error(w, "not found", http.StatusNotFound)
		return
	}
	w.WriteHeader(http.StatusNoContent)
}

// claudeErrorMessage turns a Claude API error into a message that's safe and
// useful to show a client, instead of a bare 500 with no indication of cause
// (e.g. missing API key vs. rate limiting vs. an oversized/unreadable image).
func claudeErrorMessage(err error) string {
	var apiErr *anthropic.Error
	if errors.As(err, &apiErr) {
		switch apiErr.StatusCode {
		case http.StatusUnauthorized, http.StatusForbidden:
			return "Claude API rejected the request: invalid or missing API key"
		case http.StatusTooManyRequests:
			return "Claude API rate limit exceeded, please try again shortly"
		case http.StatusRequestEntityTooLarge:
			return "the file is too large for Claude API to process"
		case http.StatusBadRequest:
			return "Claude API rejected the file (" + string(apiErr.Type()) + ")"
		case http.StatusServiceUnavailable, 529:
			return "Claude API is temporarily overloaded, please try again shortly"
		default:
			return fmt.Sprintf("Claude API error (status %d, %s)", apiErr.StatusCode, apiErr.Type())
		}
	}
	// Not an API error (e.g. missing credentials, network failure) — the
	// SDK's message is already specific and safe to surface as-is.
	return err.Error()
}

// Output budgets for the receipt analysis call. A PDF is often a multi-page
// statement or order history, whose JSON is far longer than a single
// receipt photo's.
//
// Thinking is turned off (see noThinking) because it counts against the same
// budget, and can use all of it before any JSON is written.
const (
	imageMaxTokens = 4096
	pdfMaxTokens   = 16000
)

var noThinking = anthropic.ThinkingConfigParamUnion{OfDisabled: &anthropic.ThinkingConfigDisabledParam{}}

// analyzeReceiptWithClaude extracts the transactions from an uploaded
// receipt. Images go to Claude as image blocks and PDFs (mediaType
// application/pdf) as document blocks.
func analyzeReceiptWithClaude(ctx context.Context, fileBytes []byte, mediaType string, categories []model.Category) (string, error) {
	client := anthropic.NewClient()
	encoded := base64.StdEncoding.EncodeToString(fileBytes)

	var fileBlock anthropic.ContentBlockParamUnion
	maxTokens := int64(imageMaxTokens)
	if mediaType == pdfMediaType {
		fileBlock = anthropic.NewDocumentBlock(anthropic.Base64PDFSourceParam{Data: encoded})
		maxTokens = pdfMaxTokens
	} else {
		fileBlock = anthropic.NewImageBlockBase64(mediaType, encoded)
	}

	categoryInstruction := "Leave \"category_id\" null — no categories are available."
	if len(categories) > 0 {
		pairs := make([]string, len(categories))
		for i, c := range categories {
			pairs[i] = fmt.Sprintf("%d=%s", c.ID, c.Name)
		}
		categoryInstruction = fmt.Sprintf(
			"Assign the best-matching category id to \"category_id\" for both the transaction and each item, choosing only from this list (id=name): %s. If nothing fits well, set \"category_id\" to null rather than guessing.",
			strings.Join(pairs, ", "),
		)
	}

	today := time.Now().Format("2006-01-02")
	prompt := fmt.Sprintf(`Analyze this receipt (an image or a PDF document) and extract all transactions
visible. It may be a single receipt, or it may be something like an
order-history list or a statement that covers several separate purchases —
decide which one this is before extracting.

Today's date is %s.

Return ONLY a JSON array with this exact structure (no markdown, no explanation):
[
  {
    "merchant": "store name",
    "amount": 0.00,
    "currency": "3-letter code",
    "other_amounts": [
      { "currency": "3-letter code", "amount": 0.00 }
    ],
    "transaction_date": "YYYY-MM-DD",
    "type": "expense",
    "notes": "optional notes",
    "category_id": 0,
    "spending_type": "one_time",
    "importance_level": 3,
    "items": [
      { "description": "item name", "amount": 0.00, "quantity": 1, "category_id": 0 }
    ]
  }
]

Rules:
- Return one object per distinct transaction, not one per line item: a single
  receipt from one checkout is one transaction even if it lists many
  products — list those products under "items" instead
- Treat it as multiple transactions only when it shows several independent
  purchases or charges, each with its own merchant/order and date — e.g. an
  Amazon order-history screenshot listing several orders, a bank or card
  statement listing several charges, or a photo or PDF containing more than
  one separate receipt. Return one object per such purchase, using that
  purchase's own line items (if shown) under "items"
- If it shows just one receipt, return an array with a single object
- amount is the total amount paid per transaction
- currency should be inferred from symbols or context (default to AED if unknown)
- other_amounts: whenever the file shows a transaction's total in more than one currency, list every one of them: put the currency actually paid in amount/currency, and each other currency's total here. This includes converted or approximate values, however small or faint (e.g. "Rp 225,000" paid with "≈ AED 50.00" under it, "AED 50.00 / USD 13.61", a card slip showing both the local and the billed currency, or a statement line with the original foreign amount). Only copy amounts that are shown — never convert or estimate one yourself. Omit other_amounts (or use []) when only one currency appears, and never repeat the main currency in it
- transaction_date should be the date on the receipt (default to today if not found). If the year isn't shown or is otherwise unclear, use today's year rather than guessing an older one
- items should list individual line items if visible; omit the items field if none are visible
- item quantity is the number of units of that item purchased, if shown on the receipt (e.g. "2x", "3 @ $1.00"); default it to 1 if no quantity is indicated
- type is always "expense" for receipts
- category_id must be one of the given ids (as a JSON number), or null — never invent an id or return a category name
- spending_type is "living_cost" for recurring baseline expenses (groceries/staples, utilities, rent, subscriptions, insurance, routine commute), or "one_time" for discretionary/one-off purchases (dining out, entertainment, gadgets, gifts, ad-hoc shopping, travel); default to "one_time" if unclear
- importance_level is an integer 1-5 rating how essential the spend is: 5 for essential/unavoidable (groceries, utilities, medical, debt payments), 3 for routine/moderate spend, 1 for fully discretionary spend (entertainment, impulse purchases); default to 3 if unclear
- %s`, today, categoryInstruction)

	msg, err := client.Messages.New(ctx, anthropic.MessageNewParams{
		Model:     claudeModel,
		MaxTokens: maxTokens,
		Thinking:  noThinking,
		Messages: []anthropic.MessageParam{
			anthropic.NewUserMessage(
				fileBlock,
				anthropic.NewTextBlock(prompt),
			),
		},
	})
	if err != nil {
		return "", fmt.Errorf("claude api: %w", err)
	}

	for _, block := range msg.Content {
		if block.Type == "text" {
			return extractJSON(block.Text, "[", "]"), nil
		}
	}
	return "", fmt.Errorf("no text content in claude response (stop reason: %s)", msg.StopReason)
}

// extractJSON cuts the JSON value out of a reply. Claude is asked for JSON only,
// but can still introduce it with a sentence or wrap it in a code fence. open
// and close are the delimiters of the expected value. A reply without them is
// returned as is, for the caller's parse error to report.
func extractJSON(text, open, close string) string {
	if _, fenced, ok := strings.Cut(text, "```"); ok {
		text, _, _ = strings.Cut(strings.TrimPrefix(fenced, "json"), "```")
	}
	start, end := strings.Index(text, open), strings.LastIndex(text, close)
	if start >= 0 && end > start {
		text = text[start : end+len(close)]
	}
	return strings.TrimSpace(text)
}

func (h *ReceiptHandler) uploadToDrive(receiptID int64, filename string, imageBytes []byte, mediaType string) {
	clientID := os.Getenv("GOOGLE_CLIENT_ID")
	clientSecret := os.Getenv("GOOGLE_CLIENT_SECRET")
	refreshToken := os.Getenv("GOOGLE_REFRESH_TOKEN")
	if clientID == "" || clientSecret == "" || refreshToken == "" {
		log.Printf("receipt %d: Google Drive env vars not set, skipping upload", receiptID)
		return
	}

	ctx, cancel := context.WithTimeout(context.Background(), 2*time.Minute)
	defer cancel()

	cfg := &oauth2.Config{
		ClientID:     clientID,
		ClientSecret: clientSecret,
		Endpoint:     google.Endpoint,
		Scopes:       []string{drive.DriveFileScope},
	}
	httpClient := cfg.Client(ctx, &oauth2.Token{RefreshToken: refreshToken})

	svc, err := drive.NewService(ctx, option.WithHTTPClient(httpClient))
	if err != nil {
		log.Printf("receipt %d: drive service error: %v", receiptID, err)
		return
	}

	f := &drive.File{
		Name:     filename,
		MimeType: mediaType,
	}
	if folderID := os.Getenv("GOOGLE_DRIVE_FOLDER_ID"); folderID != "" {
		f.Parents = []string{folderID}
	}

	created, err := svc.Files.Create(f).
		Media(bytes.NewReader(imageBytes)).
		Fields("id").
		Do()
	if err != nil {
		log.Printf("receipt %d: drive upload error: %v", receiptID, err)
		return
	}

	_, err = svc.Permissions.Create(created.Id, &drive.Permission{
		Type: "anyone",
		Role: "reader",
	}).Do()
	if err != nil {
		log.Printf("receipt %d: drive set public error: %v", receiptID, err)
		return
	}

	driveURL := "https://drive.google.com/file/d/" + created.Id + "/view"
	if err := h.store.UpdateDriveURL(context.Background(), receiptID, driveURL); err != nil {
		log.Printf("receipt %d: update drive url error: %v", receiptID, err)
	}
	log.Printf("receipt %d: uploaded to drive: %s", receiptID, driveURL)
}

func minifyJSON(s string) string {
	var buf bytes.Buffer
	if err := json.Compact(&buf, []byte(s)); err != nil {
		return s
	}
	return buf.String()
}

func mustParseID(s string) int64 {
	var id int64
	fmt.Sscan(s, &id)
	return id
}

func generateFilename(receiptDate, merchant, ext string) string {
	added := time.Now().Format("20060102")

	receiptDay := added
	if t, err := time.Parse("2006-01-02", receiptDate); err == nil {
		receiptDay = t.Format("20060102")
	}

	const chars = "abcdefghijklmnopqrstuvwxyz0123456789"
	b := make([]byte, 10)
	for i := range b {
		b[i] = chars[rand.Intn(len(chars))]
	}
	random := string(b)

	merchantSlug := slugify(merchant)
	if merchantSlug != "" {
		return fmt.Sprintf("%s-receipt-%s-%s-%s%s", added, receiptDay, merchantSlug, random, ext)
	}
	return fmt.Sprintf("%s-receipt-%s-%s%s", added, receiptDay, random, ext)
}

func slugify(s string) string {
	s = strings.ToLower(strings.TrimSpace(s))
	var b strings.Builder
	for _, r := range s {
		if r >= 'a' && r <= 'z' || r >= '0' && r <= '9' {
			b.WriteRune(r)
		} else if r == ' ' || r == '-' || r == '_' {
			b.WriteByte('-')
		}
	}
	return strings.Trim(b.String(), "-")
}

const pdfMediaType = "application/pdf"

func extensionToMediaType(ext string) string {
	switch ext {
	case ".jpg", ".jpeg":
		return "image/jpeg"
	case ".png":
		return "image/png"
	case ".gif":
		return "image/gif"
	case ".webp":
		return "image/webp"
	case ".pdf":
		return pdfMediaType
	default:
		return "image/jpeg"
	}
}

// looksLikePDF reports whether data starts like a PDF. The spec lets the
// "%PDF-" marker sit anywhere in the first 1024 bytes (some generators emit
// a few bytes of junk first), so that's the window checked.
func looksLikePDF(data []byte) bool {
	head := data
	if len(head) > 1024 {
		head = head[:1024]
	}
	return bytes.Contains(head, []byte("%PDF-"))
}

// receiptFileType picks the file extension and media type for an uploaded
// receipt. A PDF is recognised by content as well as by name, since a client
// may send one without a ".pdf" extension; conversely a file named ".pdf"
// that isn't one is an error, because Claude would reject it and a queued
// job would then burn through its retries on a file that can never work.
func receiptFileType(filename string, data []byte) (ext, mediaType string, err error) {
	ext = strings.ToLower(filepath.Ext(filename))
	if looksLikePDF(data) {
		return ".pdf", pdfMediaType, nil
	}
	if ext == ".pdf" {
		return "", "", errors.New("file is not a valid PDF")
	}
	if ext == "" {
		ext = ".jpg"
	}
	return ext, extensionToMediaType(ext), nil
}
