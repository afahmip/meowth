package handler

import (
	"fmt"
	"net/http"
	"strings"
	"testing"

	"github.com/afahmip/meowth/internal/model"
)

func TestSanitizeReceiptPaymentMethod(t *testing.T) {
	choices := receiptChoices{paymentMethods: []model.PaymentMethod{{ID: 3, Name: "Cash"}}}
	id := func(n int64) *int64 { return &n }

	for _, tc := range []struct {
		name    string
		in      *int64
		choices receiptChoices
		want    *int64
	}{
		{"a listed method is kept", id(3), choices, id(3)},
		{"an unknown id is dropped", id(99), choices, nil},
		{"zero is dropped", id(0), choices, nil},
		{"none detected stays empty", nil, choices, nil},
		{"nothing to choose from", id(3), receiptChoices{}, nil},
	} {
		txn := model.ReceiptTransaction{PaymentMethodID: tc.in}
		sanitizeReceiptTransaction(&txn, tc.choices)
		got := txn.PaymentMethodID
		if (got == nil) != (tc.want == nil) || (got != nil && *got != *tc.want) {
			t.Errorf("%s: got %v, want %v", tc.name, got, tc.want)
		}
	}
}

func TestPaymentMethodInstruction(t *testing.T) {
	got := receiptChoices{paymentMethods: []model.PaymentMethod{
		{ID: 1, Name: "DBS Altitude", Type: "credit"},
		{ID: 2, Name: "Cash", Type: "cash"},
	}}.paymentMethodInstruction()

	for _, want := range []string{"1=DBS Altitude (a credit card), 2=Cash.", "never guess"} {
		if !strings.Contains(got, want) {
			t.Errorf("instruction %q is missing %q", got, want)
		}
	}
	if empty := (receiptChoices{}).paymentMethodInstruction(); !strings.Contains(empty, "null") {
		t.Errorf("with no methods the instruction should ask for null, got %q", empty)
	}
}

func TestReceiptAnalysisReturnsTheDetectedPaymentMethod(t *testing.T) {
	// The migrations seed the payment methods, so 3 is "Cash".
	for _, tc := range []struct {
		reply string
		want  any
	}{
		{"3", float64(3)},
		{"999", nil},
		{"null", nil},
	} {
		f := newUploadFixture(t, claudeReply{status: 200, text: fmt.Sprintf(
			`[{"merchant":"Cafe","amount":42.5,"currency":"AED","type":"expense","payment_method_id":%s}]`, tc.reply)})

		code, out := f.upload(itoa(f.txnID), "receipt.jpg", jpegBytes, map[string]string{"analyze": "true"})
		if code != http.StatusCreated {
			t.Fatalf("status = %d, body %v", code, out)
		}
		txn := out["transactions"].([]any)[0].(map[string]any)
		if got := txn["payment_method_id"]; got != tc.want {
			t.Errorf("reply %s: payment_method_id = %v, want %v", tc.reply, got, tc.want)
		}
	}
}
