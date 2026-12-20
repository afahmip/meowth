package model

type User struct {
	ID                       int64   `json:"id"`
	Name                     string  `json:"name"`
	PreferredCurrency        *string `json:"preferred_currency"`
	PreferredPaymentMethodID *int64  `json:"preferred_payment_method_id"`
	CreatedAt                string  `json:"created_at"`
}

// UserPreferences replaces a user's preferences as a whole: a nil field
// clears that preference rather than leaving it untouched.
type UserPreferences struct {
	PreferredCurrency        *string `json:"preferred_currency"`
	PreferredPaymentMethodID *int64  `json:"preferred_payment_method_id"`
}
