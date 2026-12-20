package handler

import (
	"reflect"
	"testing"

	"github.com/afahmip/meowth/internal/model"
)

func TestSanitizeOtherAmounts(t *testing.T) {
	tests := []struct {
		name    string
		in      []model.TransactionAmount
		primary string
		want    []model.TransactionAmount
	}{
		{
			name:    "nil stays nil so an update can leave the amounts alone",
			in:      nil,
			primary: "AED",
			want:    nil,
		},
		{
			name:    "empty stays empty so an update can clear the amounts",
			in:      []model.TransactionAmount{},
			primary: "AED",
			want:    []model.TransactionAmount{},
		},
		{
			name:    "keeps a valid amount and upper-cases the code",
			in:      []model.TransactionAmount{{Currency: " usd ", Amount: 13.61}},
			primary: "AED",
			want:    []model.TransactionAmount{{Currency: "USD", Amount: 13.61}},
		},
		{
			name: "drops the main currency, repeats, bad codes and non-positive amounts",
			in: []model.TransactionAmount{
				{Currency: "aed", Amount: 50},
				{Currency: "USD", Amount: 13.61},
				{Currency: "USD", Amount: 99},
				{Currency: "DOLLARS", Amount: 5},
				{Currency: "", Amount: 5},
				{Currency: "IDR", Amount: 0},
				{Currency: "SGD", Amount: -1},
				{Currency: "THB", Amount: 460},
			},
			primary: "AED",
			want: []model.TransactionAmount{
				{Currency: "USD", Amount: 13.61},
				{Currency: "THB", Amount: 460},
			},
		},
		{
			name:    "an unknown main currency (partial update) only dedupes within the list",
			in:      []model.TransactionAmount{{Currency: "USD", Amount: 1}, {Currency: "usd", Amount: 2}},
			primary: "",
			want:    []model.TransactionAmount{{Currency: "USD", Amount: 1}},
		},
	}

	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			got := sanitizeOtherAmounts(tt.in, tt.primary)
			if !reflect.DeepEqual(got, tt.want) {
				t.Errorf("got %#v, want %#v", got, tt.want)
			}
		})
	}
}
