package handler

import (
	"context"
	"fmt"
	"strings"

	"github.com/afahmip/meowth/internal/model"
)

// receiptChoices are the user-defined lists an analyzed receipt is matched
// against. The zero value offers nothing, so every id a reply names is dropped.
type receiptChoices struct {
	categories     []model.Category
	paymentMethods []model.PaymentMethod
}

func (h *ReceiptHandler) loadChoices(ctx context.Context) (receiptChoices, error) {
	categories, err := h.categoryStore.List(ctx)
	if err != nil {
		return receiptChoices{}, fmt.Errorf("list categories: %w", err)
	}
	paymentMethods, err := h.paymentMethodStore.List(ctx)
	if err != nil {
		return receiptChoices{}, fmt.Errorf("list payment methods: %w", err)
	}
	return receiptChoices{categories: categories, paymentMethods: paymentMethods}, nil
}

func (c receiptChoices) hasCategory(id int64) bool {
	for _, category := range c.categories {
		if category.ID == id {
			return true
		}
	}
	return false
}

func (c receiptChoices) hasPaymentMethod(id int64) bool {
	for _, method := range c.paymentMethods {
		if method.ID == id {
			return true
		}
	}
	return false
}

func (c receiptChoices) categoryInstruction() string {
	if len(c.categories) == 0 {
		return `Leave "category_id" null — no categories are available.`
	}
	pairs := make([]string, len(c.categories))
	for i, category := range c.categories {
		pairs[i] = fmt.Sprintf("%d=%s", category.ID, category.Name)
	}
	return fmt.Sprintf(
		`Assign the best-matching category id to "category_id" for both the transaction and each item, choosing only from this list (id=name): %s. If nothing fits well, set "category_id" to null rather than guessing.`,
		strings.Join(pairs, ", "),
	)
}

func (c receiptChoices) paymentMethodInstruction() string {
	if len(c.paymentMethods) == 0 {
		return `Leave "payment_method_id" null — no payment methods are available.`
	}
	pairs := make([]string, len(c.paymentMethods))
	for i, method := range c.paymentMethods {
		pairs[i] = fmt.Sprintf("%d=%s", method.ID, method.Name)
		if method.Type == "credit" {
			pairs[i] += " (a credit card)"
		}
	}
	return fmt.Sprintf(
		`Set "payment_method_id" to the id of the payment method the file shows the transaction was paid with, choosing only from this list (id=name): %s. Only do this when the file itself says how it was paid (e.g. "CASH", "Apple Pay", a wallet or card name). If it doesn't say, or what it says could mean more than one of these (such as a card number that might be credit or debit), set it to null — never guess or pick a default.`,
		strings.Join(pairs, ", "),
	)
}
