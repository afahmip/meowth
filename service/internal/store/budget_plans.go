package store

import (
	"context"
	"database/sql"
	"errors"
	"math"

	"github.com/afahmip/meowth/internal/model"
)

// ErrUnknownCategory means an item named a category that doesn't exist.
var ErrUnknownCategory = errors.New("unknown category")

type BudgetPlanStore struct {
	db *sql.DB
}

func NewBudgetPlanStore(db *sql.DB) *BudgetPlanStore {
	return &BudgetPlanStore{db: db}
}

// roundMoney rounds to cents so summing prices doesn't leak float noise
// (0.1 + 0.2) into what clients show.
func roundMoney(v float64) float64 {
	return math.Round(v*100) / 100
}

// List returns every plan, most recently changed first, with each one's item
// count and total.
func (s *BudgetPlanStore) List(ctx context.Context) ([]model.BudgetPlanSummary, error) {
	rows, err := s.db.QueryContext(ctx, `
		SELECT p.id, p.name, p.notes, p.currency, p.created_by, u.name, p.created_at, p.updated_at,
		       COALESCE(SUM(i.amount * i.quantity), 0), COUNT(i.id)
		FROM budget_plans p
		LEFT JOIN users u ON u.id = p.created_by
		LEFT JOIN budget_plan_items i ON i.plan_id = p.id AND i.deleted_at IS NULL
		WHERE p.deleted_at IS NULL
		GROUP BY p.id
		ORDER BY p.updated_at DESC, p.id DESC
	`)
	if err != nil {
		return nil, err
	}
	defer rows.Close()

	plans := []model.BudgetPlanSummary{}
	for rows.Next() {
		var p model.BudgetPlanSummary
		if err := rows.Scan(&p.ID, &p.Name, &p.Notes, &p.Currency, &p.CreatedBy, &p.CreatedByName,
			&p.CreatedAt, &p.UpdatedAt, &p.Total, &p.ItemCount); err != nil {
			return nil, err
		}
		p.Total = roundMoney(p.Total)
		plans = append(plans, p)
	}
	return plans, rows.Err()
}

// Get returns one plan with its items in the order they were entered, or
// nil when there's no such (non-deleted) plan.
func (s *BudgetPlanStore) Get(ctx context.Context, id int64) (*model.BudgetPlan, error) {
	var p model.BudgetPlan
	err := s.db.QueryRowContext(ctx, `
		SELECT p.id, p.name, p.notes, p.currency, p.created_by, u.name, p.created_at, p.updated_at
		FROM budget_plans p
		LEFT JOIN users u ON u.id = p.created_by
		WHERE p.id = ? AND p.deleted_at IS NULL
	`, id).Scan(&p.ID, &p.Name, &p.Notes, &p.Currency, &p.CreatedBy, &p.CreatedByName, &p.CreatedAt, &p.UpdatedAt)
	if err == sql.ErrNoRows {
		return nil, nil
	}
	if err != nil {
		return nil, err
	}

	rows, err := s.db.QueryContext(ctx, `
		SELECT id, description, amount, quantity, category_id
		FROM budget_plan_items
		WHERE plan_id = ? AND deleted_at IS NULL
		ORDER BY position, id
	`, p.ID)
	if err != nil {
		return nil, err
	}
	defer rows.Close()

	p.Items = []model.BudgetPlanItem{}
	var total float64
	for rows.Next() {
		var it model.BudgetPlanItem
		if err := rows.Scan(&it.ID, &it.Description, &it.Amount, &it.Quantity, &it.CategoryID); err != nil {
			return nil, err
		}
		it.Total = roundMoney(it.Amount * float64(it.Quantity))
		total += it.Amount * float64(it.Quantity)
		p.Items = append(p.Items, it)
	}
	if err := rows.Err(); err != nil {
		return nil, err
	}
	p.Total = roundMoney(total)
	p.ItemCount = len(p.Items)
	return &p, nil
}

func (s *BudgetPlanStore) Create(ctx context.Context, input model.BudgetPlanInput, createdBy int64) (int64, error) {
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return 0, err
	}
	defer tx.Rollback()

	res, err := tx.ExecContext(ctx, `
		INSERT INTO budget_plans (name, notes, currency, created_by) VALUES (?, ?, ?, ?)`,
		input.Name, input.Notes, input.Currency, createdBy,
	)
	if err != nil {
		return 0, err
	}
	id, _ := res.LastInsertId()

	if err := insertPlanItems(ctx, tx, id, input.Items); err != nil {
		return 0, err
	}
	return id, tx.Commit()
}

// Update replaces a plan's name, notes, currency and items wholesale — the
// clients edit a plan as one document. The previous items are soft-deleted
// (kept with deleted_at set, like everything else here) and the new ones
// inserted. Reports false when there's no such plan.
func (s *BudgetPlanStore) Update(ctx context.Context, id int64, input model.BudgetPlanInput) (bool, error) {
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return false, err
	}
	defer tx.Rollback()

	res, err := tx.ExecContext(ctx, `
		UPDATE budget_plans
		SET name = ?, notes = ?, currency = ?, updated_at = datetime('now')
		WHERE id = ? AND deleted_at IS NULL`,
		input.Name, input.Notes, input.Currency, id,
	)
	if err != nil {
		return false, err
	}
	if n, _ := res.RowsAffected(); n == 0 {
		return false, nil
	}

	if _, err := tx.ExecContext(ctx, `
		UPDATE budget_plan_items SET deleted_at = datetime('now')
		WHERE plan_id = ? AND deleted_at IS NULL`, id); err != nil {
		return false, err
	}
	if err := insertPlanItems(ctx, tx, id, input.Items); err != nil {
		return false, err
	}
	return true, tx.Commit()
}

// Delete soft-deletes a plan along with its items.
func (s *BudgetPlanStore) Delete(ctx context.Context, id int64) (bool, error) {
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return false, err
	}
	defer tx.Rollback()

	res, err := tx.ExecContext(ctx, `
		UPDATE budget_plans SET deleted_at = datetime('now')
		WHERE id = ? AND deleted_at IS NULL`, id)
	if err != nil {
		return false, err
	}
	if n, _ := res.RowsAffected(); n == 0 {
		return false, nil
	}

	if _, err := tx.ExecContext(ctx, `
		UPDATE budget_plan_items SET deleted_at = datetime('now')
		WHERE plan_id = ? AND deleted_at IS NULL`, id); err != nil {
		return false, err
	}
	return true, tx.Commit()
}

// insertPlanItems adds the items in order. Category ids are checked first so
// a bad one is reported as such rather than as a foreign-key failure. Only
// existence matters: an item may keep pointing at a category that has since
// been soft-deleted, so a plan stays editable.
func insertPlanItems(ctx context.Context, tx *sql.Tx, planID int64, items []model.BudgetPlanItemInput) error {
	known := map[int64]bool{}
	for _, it := range items {
		if it.CategoryID == nil || known[*it.CategoryID] {
			continue
		}
		var n int
		if err := tx.QueryRowContext(ctx, `SELECT COUNT(*) FROM categories WHERE id = ?`, *it.CategoryID).Scan(&n); err != nil {
			return err
		}
		if n == 0 {
			return ErrUnknownCategory
		}
		known[*it.CategoryID] = true
	}

	for position, it := range items {
		if _, err := tx.ExecContext(ctx, `
			INSERT INTO budget_plan_items (plan_id, description, amount, quantity, category_id, position)
			VALUES (?, ?, ?, ?, ?, ?)`,
			planID, it.Description, it.Amount, quantityOrDefault(it.Quantity), it.CategoryID, position,
		); err != nil {
			return err
		}
	}
	return nil
}
