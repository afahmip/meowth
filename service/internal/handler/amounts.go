package handler

import (
	"strings"

	"github.com/afahmip/meowth/internal/model"
)

// sanitizeOtherAmounts cleans a list of other-currency amounts, whether it
// came from a client or from Claude's reading of a receipt: currency codes
// are upper-cased and must be three letters, amounts must be positive, and a
// currency is kept only once and only if it differs from the transaction's
// own. Anything else is dropped rather than rejected, in line with how the
// other loosely-validated fields are handled.
//
// A nil list stays nil — on update that means "not provided, leave as is" —
// while any other input yields a non-nil (possibly empty) list.
func sanitizeOtherAmounts(in []model.TransactionAmount, primaryCurrency string) []model.TransactionAmount {
	if in == nil {
		return nil
	}

	seen := map[string]bool{strings.ToUpper(strings.TrimSpace(primaryCurrency)): true}
	out := []model.TransactionAmount{}
	for _, a := range in {
		code := strings.ToUpper(strings.TrimSpace(a.Currency))
		if !currencyCode.MatchString(code) || a.Amount <= 0 || seen[code] {
			continue
		}
		seen[code] = true
		out = append(out, model.TransactionAmount{Currency: code, Amount: a.Amount})
	}
	return out
}
