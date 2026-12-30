package main

import (
	"context"
	"database/sql"
	"log"
	"net/http"
	"os"
	"time"

	"github.com/afahmip/meowth/internal/handler"
	"github.com/afahmip/meowth/internal/migrate"
	"github.com/afahmip/meowth/internal/store"
	_ "modernc.org/sqlite"
)

func main() {
	dbPath := os.Getenv("DB_PATH")
	if dbPath == "" {
		dbPath = "./meowth.db"
	}

	db, err := sql.Open("sqlite", dbPath)
	if err != nil {
		log.Fatalf("open db: %v", err)
	}
	defer db.Close()

	migrate.Run(db)

	if os.Getenv("SEED") == "true" {
		seedIfEmpty(db)
	}

	userStore := store.NewUserStore(db)
	accountStore := store.NewAccountStore(db)
	categoryStore := store.NewCategoryStore(db)
	paymentMethodStore := store.NewPaymentMethodStore(db)
	userHandler := handler.NewUserHandler(userStore, paymentMethodStore)
	txnHandler := handler.NewTransactionHandler(store.NewTransactionStore(db), accountStore)
	catHandler := handler.NewCategoryHandler(categoryStore)
	pmHandler := handler.NewPaymentMethodHandler(paymentMethodStore)
	accHandler := handler.NewAccountHandler(accountStore)
	receiptHandler := handler.NewReceiptHandler(store.NewReceiptImageStore(db), categoryStore, paymentMethodStore, store.NewReceiptJobStore(db))
	receiptEmailHandler := handler.NewReceiptEmailHandler(store.NewReceiptEmailStore(db))
	budgetPlanHandler := handler.NewBudgetPlanHandler(store.NewBudgetPlanStore(db))

	receiptHandler.StartWorkers(context.Background())

	mux := http.NewServeMux()

	mux.HandleFunc("GET /healthz", func(w http.ResponseWriter, r *http.Request) {
		w.Write([]byte("ok"))
	})

	mux.HandleFunc("GET /users", userHandler.List)
	mux.HandleFunc("GET /users/me", handler.RequireUser(userHandler.Me))
	mux.HandleFunc("PUT /users/me/preferences", handler.RequireUser(userHandler.UpdatePreferences))

	mux.HandleFunc("GET /accounts", accHandler.List)
	mux.HandleFunc("POST /accounts", accHandler.Create)
	mux.HandleFunc("PATCH /accounts/{id}", accHandler.Update)

	mux.HandleFunc("GET /categories", catHandler.List)
	mux.HandleFunc("POST /categories", catHandler.Create)
	mux.HandleFunc("PATCH /categories/{id}", catHandler.Update)
	mux.HandleFunc("DELETE /categories/{id}", catHandler.Delete)

	mux.HandleFunc("GET /payment-methods", pmHandler.List)
	mux.HandleFunc("POST /payment-methods", pmHandler.Create)
	mux.HandleFunc("PATCH /payment-methods/{id}", pmHandler.Update)
	mux.HandleFunc("DELETE /payment-methods/{id}", pmHandler.Delete)

	mux.HandleFunc("GET /budget-plans", budgetPlanHandler.List)
	mux.HandleFunc("GET /budget-plans/{id}", budgetPlanHandler.Get)
	mux.HandleFunc("POST /budget-plans", handler.RequireUser(budgetPlanHandler.Create))
	mux.HandleFunc("PUT /budget-plans/{id}", budgetPlanHandler.Update)
	mux.HandleFunc("DELETE /budget-plans/{id}", budgetPlanHandler.Delete)

	mux.HandleFunc("GET /transactions", txnHandler.List)
	mux.HandleFunc("GET /transactions/summary", txnHandler.Summary)
	mux.HandleFunc("POST /transactions", handler.RequireUser(txnHandler.Create))
	mux.HandleFunc("PATCH /transactions/{id}", txnHandler.Update)
	mux.HandleFunc("DELETE /transactions/{id}", txnHandler.Delete)
	mux.HandleFunc("POST /transactions/{id}/items", txnHandler.AddItems)
	mux.HandleFunc("PATCH /transactions/{id}/items/{item_id}", txnHandler.UpdateItem)
	mux.HandleFunc("DELETE /transactions/{id}/items/{item_id}", txnHandler.DeleteItem)
	// Can run a Claude analysis when asked (analyze=true), so it gets the same
	// generous timeout as the other analyze routes.
	mux.HandleFunc("POST /transactions/{id}/receipt", handler.RequireUser(http.TimeoutHandler(
		http.HandlerFunc(receiptHandler.UploadForTransaction),
		5*time.Minute,
		"request timed out",
	).ServeHTTP))

	mux.HandleFunc("GET /receipts", receiptHandler.List)
	mux.HandleFunc("GET /receipt-emails", receiptEmailHandler.List)
	mux.HandleFunc("POST /receipts/analyze", handler.RequireUser(http.TimeoutHandler(
		http.HandlerFunc(receiptHandler.Analyze),
		5*time.Minute,
		"request timed out",
	).ServeHTTP))
	mux.HandleFunc("PATCH /receipts/{id}/transaction", receiptHandler.AssignTransaction)
	mux.HandleFunc("DELETE /receipts/{id}", receiptHandler.Discard)
	mux.HandleFunc("POST /receipts/jobs", handler.RequireUser(receiptHandler.CreateJob))
	mux.HandleFunc("GET /receipts/jobs", receiptHandler.ListJobs)
	mux.HandleFunc("POST /receipts/jobs/{id}/retry", receiptHandler.RetryJob)
	mux.HandleFunc("POST /receipts/analyze/email", handler.RequireUser(http.TimeoutHandler(
		http.HandlerFunc(receiptEmailHandler.AnalyzeEmail),
		5*time.Minute,
		"request timed out",
	).ServeHTTP))
	mux.HandleFunc("PATCH /receipt-emails/{id}/transaction", receiptEmailHandler.AssignTransaction)

	port := os.Getenv("PORT")
	if port == "" {
		port = "8080"
	}
	log.Printf("listening on :%s", port)
	log.Fatal(http.ListenAndServe(":"+port, handler.WithUser(userStore, mux)))
}
