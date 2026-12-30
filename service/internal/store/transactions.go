package store

import (
	"context"
	"database/sql"
	"regexp"
	"sort"
	"strconv"
	"strings"

	"github.com/afahmip/meowth/internal/model"
)

type TransactionStore struct {
	db *sql.DB
}

func NewTransactionStore(db *sql.DB) *TransactionStore {
	return &TransactionStore{db: db}
}

var numericKeyword = regexp.MustCompile(`^\d+(\.\d*)?$`)

// keywordAmount reads a search keyword as an amount. Commas are thousands
// separators. ok is false when the keyword isn't a number.
func keywordAmount(keyword string) (amount float64, ok bool) {
	s := strings.ReplaceAll(strings.TrimSpace(keyword), ",", "")
	if !numericKeyword.MatchString(s) {
		return 0, false
	}
	amount, err := strconv.ParseFloat(s, 64)
	return amount, err == nil
}

type ListFilter struct {
	CategoryID string
	AccountID  string
	Type       string
	From       string
	To         string
	Keyword    string
	Limit      int
	Offset     int
}

// List returns at most f.Limit transactions starting at f.Offset, plus
// whether more match beyond this page.
func (s *TransactionStore) List(ctx context.Context, f ListFilter, accountStore *AccountStore) ([]model.Transaction, bool, error) {
	conditions := []string{"t.deleted_at IS NULL"}
	args := []any{}

	if f.CategoryID != "" {
		conditions = append(conditions, "t.category_id = ?")
		args = append(args, f.CategoryID)
	}
	if f.AccountID != "" {
		conditions = append(conditions, "(t.account_id = ? OR t.to_account_id = ?)")
		args = append(args, f.AccountID, f.AccountID)
	}
	if f.Type != "" {
		conditions = append(conditions, "t.type = ?")
		args = append(args, f.Type)
	}
	if f.From != "" {
		conditions = append(conditions, "t.transaction_date >= ?")
		args = append(args, f.From)
	}
	if f.To != "" {
		conditions = append(conditions, "t.transaction_date <= ?")
		args = append(args, f.To)
	}
	if f.Keyword != "" {
		match := "t.merchant LIKE ? OR ti.description LIKE ?"
		like := "%" + f.Keyword + "%"
		args = append(args, like, like)
		// A number also finds transactions of exactly that total, whether
		// in their own currency or another they carry. The tolerance only
		// absorbs float rounding.
		if amount, ok := keywordAmount(f.Keyword); ok {
			match += ` OR ABS(t.amount - ?) < 0.000001
				OR EXISTS (SELECT 1 FROM transaction_amounts ta
				           WHERE ta.transaction_id = t.id AND ta.deleted_at IS NULL
				             AND ABS(ta.amount - ?) < 0.000001)`
			args = append(args, amount, amount)
		}
		conditions = append(conditions, "("+match+")")
	}

	where := ""
	if len(conditions) > 0 {
		where = "WHERE " + strings.Join(conditions, " AND ")
	}

	// Fetch one extra row beyond the page so hasMore can be reported without
	// a separate COUNT query, then trim it off below.
	pageArgs := append(append([]any{}, args...), f.Limit+1, f.Offset)
	rows, err := s.db.QueryContext(ctx, `
		SELECT DISTINCT t.id, t.source, t.merchant, t.amount, t.currency,
		       t.transaction_date, t.category_id, t.type, t.spending_type, t.importance_level,
		       t.payment_method_id, t.account_id, t.to_account_id, t.gmail_message_id,
		       t.created_by, u.name, t.created_at
		FROM transactions t
		LEFT JOIN transaction_items ti ON ti.transaction_id = t.id AND ti.deleted_at IS NULL
		LEFT JOIN users u ON u.id = t.created_by
		`+where+`
		ORDER BY t.transaction_date DESC, t.created_at DESC
		LIMIT ? OFFSET ?
	`, pageArgs...)
	if err != nil {
		return nil, false, err
	}
	defer rows.Close()

	var txns []model.Transaction
	for rows.Next() {
		var t model.Transaction
		if err := rows.Scan(
			&t.ID, &t.Source, &t.Merchant, &t.Amount, &t.Currency,
			&t.TransactionDate, &t.CategoryID, &t.Type, &t.SpendingType, &t.ImportanceLevel,
			&t.PaymentMethodID, &t.AccountID, &t.ToAccountID, &t.GmailMessageID,
			&t.CreatedBy, &t.CreatedByName, &t.CreatedAt,
		); err != nil {
			return nil, false, err
		}
		t.Items = []model.TransactionItem{}
		t.OtherAmounts = []model.TransactionAmount{}
		txns = append(txns, t)
	}

	hasMore := len(txns) > f.Limit
	if hasMore {
		txns = txns[:f.Limit]
	}
	if txns == nil {
		return []model.Transaction{}, false, nil
	}

	if err := s.attachItems(ctx, txns); err != nil {
		return nil, false, err
	}
	if err := s.attachOtherAmounts(ctx, txns); err != nil {
		return nil, false, err
	}
	if err := s.attachAccounts(ctx, txns, accountStore); err != nil {
		return nil, false, err
	}
	if err := s.attachReceiptImages(ctx, txns); err != nil {
		return nil, false, err
	}
	return txns, hasMore, nil
}

func (s *TransactionStore) attachItems(ctx context.Context, txns []model.Transaction) error {
	ids := make([]string, len(txns))
	idxMap := map[int64]int{}
	for i, t := range txns {
		ids[i] = intStr(t.ID)
		idxMap[t.ID] = i
	}

	rows, err := s.db.QueryContext(ctx, `
		SELECT id, transaction_id, description, amount, quantity, category_id, created_at
		FROM transaction_items
		WHERE transaction_id IN (`+strings.Join(ids, ",")+`) AND deleted_at IS NULL
		ORDER BY id
	`)
	if err != nil {
		return err
	}
	defer rows.Close()

	for rows.Next() {
		var item model.TransactionItem
		var txnID int64
		rows.Scan(&item.ID, &txnID, &item.Description, &item.Amount, &item.Quantity, &item.CategoryID, &item.CreatedAt)
		if idx, ok := idxMap[txnID]; ok {
			txns[idx].Items = append(txns[idx].Items, item)
		}
	}
	return nil
}

func (s *TransactionStore) attachOtherAmounts(ctx context.Context, txns []model.Transaction) error {
	ids := make([]string, len(txns))
	idxMap := map[int64]int{}
	for i, t := range txns {
		ids[i] = intStr(t.ID)
		idxMap[t.ID] = i
	}

	rows, err := s.db.QueryContext(ctx, `
		SELECT transaction_id, currency, amount
		FROM transaction_amounts
		WHERE transaction_id IN (`+strings.Join(ids, ",")+`) AND deleted_at IS NULL
		ORDER BY id
	`)
	if err != nil {
		return err
	}
	defer rows.Close()

	for rows.Next() {
		var txnID int64
		var a model.TransactionAmount
		if err := rows.Scan(&txnID, &a.Currency, &a.Amount); err != nil {
			return err
		}
		if idx, ok := idxMap[txnID]; ok {
			txns[idx].OtherAmounts = append(txns[idx].OtherAmounts, a)
		}
	}
	return rows.Err()
}

// attachReceiptImages links each transaction back to the photo it was
// scanned from, if any (a row in receipt_image_transactions is only added
// once a scanned receipt's drafts are saved — see ReceiptImageStore). A
// single receipt image can be linked to more than one transaction (e.g. an
// Amazon order-history screenshot split into separate orders), so this is a
// many-to-one lookup from each transaction's side.
func (s *TransactionStore) attachReceiptImages(ctx context.Context, txns []model.Transaction) error {
	ids := make([]string, len(txns))
	for i, t := range txns {
		ids[i] = intStr(t.ID)
	}

	rows, err := s.db.QueryContext(ctx, `
		SELECT rit.transaction_id, ari.drive_url, ari.filename
		FROM receipt_image_transactions rit
		JOIN analyzed_receipt_images ari ON ari.id = rit.receipt_image_id
		WHERE rit.transaction_id IN (`+strings.Join(ids, ",")+`) AND ari.drive_url IS NOT NULL
	`)
	if err != nil {
		return err
	}
	defer rows.Close()

	type receiptRef struct {
		url   string
		isPDF bool
	}
	refs := map[int64]receiptRef{}
	for rows.Next() {
		var txnID int64
		var url, filename string
		if err := rows.Scan(&txnID, &url, &filename); err != nil {
			return err
		}
		// Uploaded filenames are generated server-side with an extension
		// matching the detected file type (see receiptFileType), so ".pdf"
		// reliably marks a PDF receipt — which the Drive image URL can't
		// render, so clients show a placeholder and link out instead.
		refs[txnID] = receiptRef{url: url, isPDF: strings.HasSuffix(strings.ToLower(filename), ".pdf")}
	}

	for i := range txns {
		if ref, ok := refs[txns[i].ID]; ok {
			url := ref.url
			txns[i].ReceiptImageURL = &url
			txns[i].ReceiptIsPDF = ref.isPDF
		}
	}
	return nil
}

func (s *TransactionStore) attachAccounts(ctx context.Context, txns []model.Transaction, accountStore *AccountStore) error {
	idSet := map[int64]struct{}{}
	for _, t := range txns {
		if t.AccountID != nil {
			idSet[*t.AccountID] = struct{}{}
		}
		if t.ToAccountID != nil {
			idSet[*t.ToAccountID] = struct{}{}
		}
	}
	if len(idSet) == 0 {
		return nil
	}

	ids := make([]int64, 0, len(idSet))
	for id := range idSet {
		ids = append(ids, id)
	}

	accounts, err := accountStore.GetByIDs(ctx, ids)
	if err != nil {
		return err
	}

	for i := range txns {
		if txns[i].AccountID != nil {
			txns[i].Account = accounts[*txns[i].AccountID]
		}
		if txns[i].ToAccountID != nil {
			txns[i].ToAccount = accounts[*txns[i].ToAccountID]
		}
	}
	return nil
}

func (s *TransactionStore) Create(ctx context.Context, input model.TransactionInput, createdBy int64) (int64, error) {
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return 0, err
	}
	defer tx.Rollback()

	res, err := tx.ExecContext(ctx, `
		INSERT INTO transactions (source, merchant, amount, currency, transaction_date, category_id, type, spending_type, importance_level, payment_method_id, account_id, to_account_id, created_by)
		VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)`,
		input.Source, input.Merchant, input.Amount, input.Currency,
		input.TransactionDate, input.CategoryID, input.Type, input.SpendingType, input.ImportanceLevel,
		input.PaymentMethodID, input.AccountID, input.ToAccountID, createdBy,
	)
	if err != nil {
		return 0, err
	}
	txnID, _ := res.LastInsertId()

	for _, item := range input.Items {
		if _, err := tx.ExecContext(ctx, `
			INSERT INTO transaction_items (transaction_id, description, amount, quantity, category_id)
			VALUES (?, ?, ?, ?, ?)`,
			txnID, item.Description, item.Amount, quantityOrDefault(item.Quantity), item.CategoryID,
		); err != nil {
			return 0, err
		}
	}

	if err := insertOtherAmounts(ctx, tx, txnID, input.OtherAmounts); err != nil {
		return 0, err
	}

	return txnID, tx.Commit()
}

// Update overwrites category_id and payment_method_id outright rather than
// COALESCE-preserving them like the other fields, because the mobile edit
// form always sends whatever is currently selected (including none) — a
// plain merge would make it impossible to ever clear either back to unset.
// The other-currency amounts follow the same idea but keyed on presence:
// when the request carries them (even as an empty list) they're replaced
// wholesale, and when it doesn't they're left alone.
func (s *TransactionStore) Update(ctx context.Context, id string, input model.TransactionInput) (bool, error) {
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return false, err
	}
	defer tx.Rollback()

	res, err := tx.ExecContext(ctx, `
		UPDATE transactions
		SET merchant = COALESCE(?, merchant),
		    amount = CASE WHEN ? != 0 THEN ? ELSE amount END,
		    currency = COALESCE(NULLIF(?, ''), currency),
		    transaction_date = COALESCE(?, transaction_date),
		    category_id = ?,
		    type = COALESCE(NULLIF(?, ''), type),
		    spending_type = COALESCE(NULLIF(?, ''), spending_type),
		    importance_level = CASE WHEN ? != 0 THEN ? ELSE importance_level END,
		    payment_method_id = ?,
		    account_id = COALESCE(?, account_id),
		    to_account_id = COALESCE(?, to_account_id)
		WHERE id = ? AND deleted_at IS NULL`,
		input.Merchant,
		input.Amount, input.Amount,
		input.Currency,
		input.TransactionDate,
		input.CategoryID,
		input.Type,
		input.SpendingType,
		input.ImportanceLevel, input.ImportanceLevel,
		input.PaymentMethodID,
		input.AccountID,
		input.ToAccountID,
		id,
	)
	if err != nil {
		return false, err
	}
	n, _ := res.RowsAffected()
	if n == 0 {
		return false, nil
	}

	if input.OtherAmounts != nil {
		if _, err := tx.ExecContext(ctx, `
			UPDATE transaction_amounts SET deleted_at = datetime('now')
			WHERE transaction_id = ? AND deleted_at IS NULL`, id); err != nil {
			return false, err
		}
		txnID, _ := strconv.ParseInt(id, 10, 64)
		if err := insertOtherAmounts(ctx, tx, txnID, input.OtherAmounts); err != nil {
			return false, err
		}
	}

	return true, tx.Commit()
}

func insertOtherAmounts(ctx context.Context, tx *sql.Tx, txnID int64, amounts []model.TransactionAmount) error {
	for _, a := range amounts {
		if _, err := tx.ExecContext(ctx, `
			INSERT INTO transaction_amounts (transaction_id, currency, amount)
			VALUES (?, ?, ?)`,
			txnID, a.Currency, a.Amount,
		); err != nil {
			return err
		}
	}
	return nil
}

func (s *TransactionStore) Exists(ctx context.Context, id string) (bool, error) {
	var count int
	err := s.db.QueryRowContext(ctx, `SELECT COUNT(*) FROM transactions WHERE id = ? AND deleted_at IS NULL`, id).Scan(&count)
	return count > 0, err
}

func (s *TransactionStore) AddItems(ctx context.Context, txnID string, items []model.ItemInput) ([]int64, error) {
	ids := []int64{}
	for _, item := range items {
		res, err := s.db.ExecContext(ctx, `
			INSERT INTO transaction_items (transaction_id, description, amount, quantity, category_id)
			VALUES (?, ?, ?, ?, ?)`,
			txnID, item.Description, item.Amount, quantityOrDefault(item.Quantity), item.CategoryID,
		)
		if err != nil {
			return nil, err
		}
		id, _ := res.LastInsertId()
		ids = append(ids, id)
	}
	return ids, nil
}

func (s *TransactionStore) UpdateItem(ctx context.Context, itemID string, input model.ItemInput) (bool, error) {
	res, err := s.db.ExecContext(ctx, `
		UPDATE transaction_items
		SET description = COALESCE(NULLIF(?, ''), description),
		    amount = CASE WHEN ? != 0 THEN ? ELSE amount END,
		    quantity = CASE WHEN ? != 0 THEN ? ELSE quantity END,
		    category_id = COALESCE(?, category_id)
		WHERE id = ? AND deleted_at IS NULL`,
		input.Description,
		input.Amount, input.Amount,
		input.Quantity, input.Quantity,
		input.CategoryID,
		itemID,
	)
	if err != nil {
		return false, err
	}
	n, _ := res.RowsAffected()
	return n > 0, nil
}

func (s *TransactionStore) DeleteItem(ctx context.Context, itemID string) (bool, error) {
	res, err := s.db.ExecContext(ctx, `
		UPDATE transaction_items SET deleted_at = datetime('now')
		WHERE id = ? AND deleted_at IS NULL`, itemID)
	if err != nil {
		return false, err
	}
	n, _ := res.RowsAffected()
	return n > 0, nil
}

// quantityOrDefault defaults an item's quantity to 1 when unset (e.g. not
// detected on a receipt or omitted by a manual entry).
func quantityOrDefault(q int) int {
	if q <= 0 {
		return 1
	}
	return q
}

// Delete soft-deletes a transaction, its items and its other-currency amounts: rows are kept and marked
// deleted_at instead of being removed, so they're recoverable and excluded
// from reads (see List, Summary) rather than hard-deleted.
func (s *TransactionStore) Delete(ctx context.Context, id string) (bool, error) {
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return false, err
	}
	defer tx.Rollback()

	res, err := tx.ExecContext(ctx, `
		UPDATE transactions SET deleted_at = datetime('now')
		WHERE id = ? AND deleted_at IS NULL`, id)
	if err != nil {
		return false, err
	}
	n, _ := res.RowsAffected()
	if n == 0 {
		return false, nil
	}

	if _, err := tx.ExecContext(ctx, `
		UPDATE transaction_items SET deleted_at = datetime('now')
		WHERE transaction_id = ? AND deleted_at IS NULL`, id); err != nil {
		return false, err
	}

	if _, err := tx.ExecContext(ctx, `
		UPDATE transaction_amounts SET deleted_at = datetime('now')
		WHERE transaction_id = ? AND deleted_at IS NULL`, id); err != nil {
		return false, err
	}

	return true, tx.Commit()
}

// Summary modes: "transactions" groups by each transaction's own category;
// "items" groups by each transaction item's own category instead, so a
// receipt split across several categories is broken down at that finer
// grain rather than bucketed under the transaction's single category.
const (
	SummaryModeTransactions = "transactions"
	SummaryModeItems        = "items"
)

// Summary groups by (category, currency) rather than category alone, since
// a category's transactions aren't necessarily all in the same currency —
// summing mismatched currencies together would produce a meaningless
// number. Rows are merged back into one CategorySummary per category below,
// with Total/Percentage staying a blended (cross-currency) figure used only
// to size the summary screen's bar, and Amounts carrying the real
// per-currency breakdown.
func (s *TransactionStore) Summary(ctx context.Context, from, to, mode string) (model.TransactionSummary, error) {
	query := `
		SELECT t.category_id, COALESCE(c.name, 'Uncategorized'), COALESCE(c.emoji, ''), t.currency, SUM(t.amount)
		FROM transactions t
		LEFT JOIN categories c ON c.id = t.category_id AND c.deleted_at IS NULL
		WHERE t.type = 'expense' AND t.deleted_at IS NULL AND t.transaction_date >= ? AND t.transaction_date <= ?
		GROUP BY t.category_id, t.currency
	`
	if mode == SummaryModeItems {
		query = `
			SELECT ti.category_id, COALESCE(c.name, 'Uncategorized'), COALESCE(c.emoji, ''), t.currency, SUM(ti.amount)
			FROM transaction_items ti
			JOIN transactions t ON t.id = ti.transaction_id
			LEFT JOIN categories c ON c.id = ti.category_id AND c.deleted_at IS NULL
			WHERE t.type = 'expense' AND t.deleted_at IS NULL AND ti.deleted_at IS NULL AND t.transaction_date >= ? AND t.transaction_date <= ?
			GROUP BY ti.category_id, t.currency
		`
	} else {
		mode = SummaryModeTransactions
	}

	rows, err := s.db.QueryContext(ctx, query, from, to)
	if err != nil {
		return model.TransactionSummary{}, err
	}
	defer rows.Close()

	order := []string{}
	byCategory := map[string]*model.CategorySummary{}
	currencyTotals := map[string]float64{}

	for rows.Next() {
		var categoryID *int64
		var name, emoji, currency string
		var amount float64
		if err := rows.Scan(&categoryID, &name, &emoji, &currency, &amount); err != nil {
			return model.TransactionSummary{}, err
		}

		key := categoryKey(categoryID)
		cs, ok := byCategory[key]
		if !ok {
			cs = &model.CategorySummary{CategoryID: categoryID, CategoryName: name, CategoryEmoji: emoji}
			byCategory[key] = cs
			order = append(order, key)
		}
		cs.Total += amount
		cs.Amounts = append(cs.Amounts, model.CurrencyAmount{Currency: currency, Total: amount})
		currencyTotals[currency] += amount
	}

	summary := model.TransactionSummary{From: from, To: to, Mode: mode, Categories: []model.CategorySummary{}}
	for _, key := range order {
		cs := *byCategory[key]
		summary.Categories = append(summary.Categories, cs)
		summary.Total += cs.Total
	}
	sort.Slice(summary.Categories, func(i, j int) bool {
		return summary.Categories[i].Total > summary.Categories[j].Total
	})

	for currency, total := range currencyTotals {
		summary.Totals = append(summary.Totals, model.CurrencyAmount{Currency: currency, Total: total})
	}
	sort.Slice(summary.Totals, func(i, j int) bool {
		return summary.Totals[i].Total > summary.Totals[j].Total
	})

	if summary.Total > 0 {
		for i := range summary.Categories {
			summary.Categories[i].Percentage = summary.Categories[i].Total / summary.Total * 100
		}
	}

	return summary, nil
}

func categoryKey(id *int64) string {
	if id == nil {
		return "none"
	}
	return intStr(*id)
}

func intStr(n int64) string {
	return strconv.FormatInt(n, 10)
}
