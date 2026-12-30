package handler

import (
	"context"
	"encoding/base64"
	"encoding/json"
	"io"
	"net/http"
	"net/http/httptest"
	"testing"
)

func TestReceiptFileType(t *testing.T) {
	pdf := []byte("%PDF-1.7\n1 0 obj\n")
	jpeg := []byte{0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x10}

	tests := []struct {
		name      string
		filename  string
		data      []byte
		wantExt   string
		wantMedia string
		wantErr   bool
	}{
		{"pdf by name and content", "Statement.PDF", pdf, ".pdf", "application/pdf", false},
		{"pdf without extension", "statement", pdf, ".pdf", "application/pdf", false},
		{"pdf with wrong extension", "receipt.jpg", pdf, ".pdf", "application/pdf", false},
		{"pdf with leading junk", "a.pdf", append([]byte("\r\n  junk "), pdf...), ".pdf", "application/pdf", false},
		{"fake pdf", "receipt.pdf", jpeg, "", "", true},
		{"jpeg", "receipt.JPEG", jpeg, ".jpeg", "image/jpeg", false},
		{"png", "receipt.png", []byte("\x89PNG"), ".png", "image/png", false},
		{"no extension defaults to jpg", "receipt", jpeg, ".jpg", "image/jpeg", false},
	}
	for _, tc := range tests {
		t.Run(tc.name, func(t *testing.T) {
			ext, media, err := receiptFileType(tc.filename, tc.data)
			if (err != nil) != tc.wantErr {
				t.Fatalf("err = %v, wantErr %v", err, tc.wantErr)
			}
			if ext != tc.wantExt || media != tc.wantMedia {
				t.Errorf("got (%q, %q), want (%q, %q)", ext, media, tc.wantExt, tc.wantMedia)
			}
		})
	}
}

func TestLooksLikePDFOnlyChecksTheHead(t *testing.T) {
	late := make([]byte, 2000)
	copy(late[1500:], "%PDF-")
	if looksLikePDF(late) {
		t.Error("a %PDF- marker past the first 1024 bytes should not count")
	}
	if looksLikePDF(nil) {
		t.Error("empty data is not a PDF")
	}
}

// analyzeReceiptWithClaude builds its client from the environment, so a fake
// Messages API is wired in through ANTHROPIC_BASE_URL to capture the request.
func captureClaudeRequest(t *testing.T, mediaType string, data []byte) map[string]any {
	t.Helper()
	var got map[string]any
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		body, _ := io.ReadAll(r.Body)
		if err := json.Unmarshal(body, &got); err != nil {
			t.Errorf("request body is not JSON: %v", err)
		}
		w.Header().Set("Content-Type", "application/json")
		io.WriteString(w, `{"id":"msg_1","type":"message","role":"assistant","model":"claude-sonnet-5",`+
			`"content":[{"type":"text","text":"[{\"merchant\":\"Cafe\"}]"}],`+
			`"stop_reason":"end_turn","usage":{"input_tokens":1,"output_tokens":1}}`)
	}))
	t.Cleanup(srv.Close)
	t.Setenv("ANTHROPIC_BASE_URL", srv.URL)
	t.Setenv("ANTHROPIC_API_KEY", "test-key")

	out, err := analyzeReceiptWithClaude(context.Background(), data, mediaType, receiptChoices{})
	if err != nil {
		t.Fatalf("analyzeReceiptWithClaude: %v", err)
	}
	if out != `[{"merchant":"Cafe"}]` {
		t.Errorf("response text = %q", out)
	}
	return got
}

func firstBlock(t *testing.T, req map[string]any) map[string]any {
	t.Helper()
	msgs := req["messages"].([]any)
	content := msgs[0].(map[string]any)["content"].([]any)
	return content[0].(map[string]any)
}

func TestAnalyzeReceiptSendsPDFAsDocumentBlock(t *testing.T) {
	pdf := []byte("%PDF-1.4 fake")
	req := captureClaudeRequest(t, "application/pdf", pdf)

	if got := req["thinking"].(map[string]any)["type"]; got != "disabled" {
		t.Errorf("thinking type = %v, want disabled", got)
	}
	block := firstBlock(t, req)
	if block["type"] != "document" {
		t.Fatalf("block type = %v, want document", block["type"])
	}
	src := block["source"].(map[string]any)
	if src["type"] != "base64" || src["media_type"] != "application/pdf" {
		t.Errorf("source = %v", src)
	}
	if src["data"] != base64.StdEncoding.EncodeToString(pdf) {
		t.Errorf("source data was not the base64 PDF")
	}
	if got := req["max_tokens"].(float64); got != pdfMaxTokens {
		t.Errorf("max_tokens = %v, want %d", got, pdfMaxTokens)
	}
}

func TestAnalyzeReceiptSendsImageAsImageBlock(t *testing.T) {
	req := captureClaudeRequest(t, "image/png", []byte("\x89PNG"))

	block := firstBlock(t, req)
	if block["type"] != "image" {
		t.Fatalf("block type = %v, want image", block["type"])
	}
	if got := req["max_tokens"].(float64); got != imageMaxTokens {
		t.Errorf("max_tokens = %v, want %d", got, imageMaxTokens)
	}
}

func TestExtractJSON(t *testing.T) {
	want := `[{"items":[]}]`
	for _, reply := range []string{
		want,
		"```json\n" + want + "\n```",
		"Looking at the [statement], here it is:\n\n```json\n" + want + "\n```\nDone.",
		"Here are the transactions: " + want,
	} {
		if got := extractJSON(reply, "[", "]"); got != want {
			t.Errorf("extractJSON(%q) = %q", reply, got)
		}
	}
}
