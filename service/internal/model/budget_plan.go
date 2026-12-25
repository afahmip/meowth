package model

// BudgetPlanItem is one line of a budget plan. Amount is the price of a
// single unit, so the line costs Amount * Quantity (Total).
type BudgetPlanItem struct {
	ID          int64   `json:"id"`
	Description string  `json:"description"`
	Amount      float64 `json:"amount"`
	Quantity    int     `json:"quantity"`
	CategoryID  *int64  `json:"category_id"`
	Total       float64 `json:"total"`
}

// BudgetPlanSummary is a plan as it appears in the list: everything but the
// items themselves, with their count and combined cost instead.
type BudgetPlanSummary struct {
	ID            int64   `json:"id"`
	Name          string  `json:"name"`
	Notes         string  `json:"notes"`
	Currency      string  `json:"currency"`
	Total         float64 `json:"total"`
	ItemCount     int     `json:"item_count"`
	CreatedBy     *int64  `json:"created_by"`
	CreatedByName *string `json:"created_by_name"`
	CreatedAt     string  `json:"created_at"`
	UpdatedAt     string  `json:"updated_at"`
}

// BudgetPlan is a whole plan with its items. Every item is priced in the
// plan's single currency.
type BudgetPlan struct {
	BudgetPlanSummary
	Items []BudgetPlanItem `json:"items"`
}

// BudgetPlanInput is what a client sends to create a plan or to replace an
// existing one: updating takes the full new content, items included.
type BudgetPlanInput struct {
	Name     string                `json:"name"`
	Notes    string                `json:"notes"`
	Currency string                `json:"currency"`
	Items    []BudgetPlanItemInput `json:"items"`
}

type BudgetPlanItemInput struct {
	Description string  `json:"description"`
	Amount      float64 `json:"amount"`
	Quantity    int     `json:"quantity"`
	CategoryID  *int64  `json:"category_id"`
}
