package model

type TransactionItem struct {
	ID          int64   `json:"id"`
	Description string  `json:"description"`
	Amount      float64 `json:"amount"`
	Quantity    int     `json:"quantity"`
	CategoryID  *int64  `json:"category_id"`
	CreatedAt   string  `json:"created_at"`
}

type Transaction struct {
	ID              int64             `json:"id"`
	Source          string            `json:"source"`
	Merchant        *string           `json:"merchant"`
	Amount          float64           `json:"amount"`
	Currency        string            `json:"currency"`
	TransactionDate *string           `json:"transaction_date"`
	CategoryID      *int64            `json:"category_id"`
	Type            string            `json:"type"`
	SpendingType    string            `json:"spending_type"`
	ImportanceLevel int               `json:"importance_level"`
	PaymentMethodID *int64            `json:"payment_method_id"`
	AccountID       *int64            `json:"account_id"`
	Account         *Account          `json:"account,omitempty"`
	ToAccountID     *int64            `json:"to_account_id"`
	ToAccount       *Account          `json:"to_account,omitempty"`
	GmailMessageID  *string           `json:"gmail_message_id,omitempty"`
	ReceiptImageURL *string           `json:"receipt_image_url,omitempty"`
	CreatedBy       *int64            `json:"created_by"`
	CreatedByName   *string           `json:"created_by_name"`
	CreatedAt       string            `json:"created_at"`
	Items           []TransactionItem `json:"items"`
}

type TransactionInput struct {
	Source          string      `json:"source"`
	Merchant        *string     `json:"merchant"`
	Amount          float64     `json:"amount"`
	Currency        string      `json:"currency"`
	TransactionDate *string     `json:"transaction_date"`
	CategoryID      *int64      `json:"category_id"`
	Type            string      `json:"type"`
	SpendingType    string      `json:"spending_type"`
	ImportanceLevel int         `json:"importance_level"`
	PaymentMethodID *int64      `json:"payment_method_id"`
	AccountID       *int64      `json:"account_id"`
	ToAccountID     *int64      `json:"to_account_id"`
	Items           []ItemInput `json:"items"`
}

type ItemInput struct {
	Description string  `json:"description"`
	Amount      float64 `json:"amount"`
	Quantity    int     `json:"quantity"`
	CategoryID  *int64  `json:"category_id"`
}

type TransactionPage struct {
	Items   []Transaction `json:"items"`
	HasMore bool          `json:"has_more"`
}

// CurrencyAmount is one currency's share of a blended total — transactions
// in a period aren't necessarily all in the same currency, so a plain sum
// across them would be meaningless.
type CurrencyAmount struct {
	Currency string  `json:"currency"`
	Total    float64 `json:"total"`
}

// Total and Percentage stay blended across currencies (summing mismatched
// currencies as if they were equal) purely to size the category bar on the
// summary screen; Amounts carries the real breakdown for display.
type CategorySummary struct {
	CategoryID    *int64           `json:"category_id"`
	CategoryName  string           `json:"category_name"`
	CategoryEmoji string           `json:"category_emoji"`
	Total         float64          `json:"total"`
	Percentage    float64          `json:"percentage"`
	Amounts       []CurrencyAmount `json:"amounts"`
}

type TransactionSummary struct {
	From       string            `json:"from"`
	To         string            `json:"to"`
	Mode       string            `json:"mode"`
	Total      float64           `json:"total"`
	Totals     []CurrencyAmount  `json:"totals"`
	Categories []CategorySummary `json:"categories"`
}
