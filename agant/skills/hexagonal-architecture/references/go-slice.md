# Go Example: One Vertical Slice

Place and fetch an order, from domain to composition root. The driven port lives in the consuming `services` package, so there is no separate `ports/` package. Imports use `example.com/service` as the module path. Adapt names to the repository.

## Domain: concrete types, invariants, sentinel errors

```go
// internal/core/domain/order.go
package domain

import (
	"errors"
	"fmt"
	"time"
)

var (
	ErrNotFound     = errors.New("not found")
	ErrInvalidInput = errors.New("invalid input")
)

// Order has no json or db tags; adapters own those formats.
type Order struct {
	ID         string
	CustomerID string
	TotalCents int64
	CreatedAt  time.Time
}

func NewOrder(id, customerID string, totalCents int64, now time.Time) (Order, error) {
	if customerID == "" {
		return Order{}, fmt.Errorf("%w: customer is required", ErrInvalidInput)
	}
	if totalCents <= 0 {
		return Order{}, fmt.Errorf("%w: total must be positive", ErrInvalidInput)
	}
	return Order{ID: id, CustomerID: customerID, TotalCents: totalCents, CreatedAt: now}, nil
}
```

## Service: concrete struct, driven port declared by its consumer

```go
// internal/core/services/order.go
package services

import (
	"context"
	"fmt"
	"time"

	"example.com/service/internal/core/domain"
)

// OrderRepository is a driven port: storage is external I/O.
type OrderRepository interface {
	Save(ctx context.Context, o domain.Order) error
	// FindByID returns domain.ErrNotFound when the order does not exist.
	FindByID(ctx context.Context, id string) (domain.Order, error)
}

type OrderService struct {
	orders OrderRepository
	newID  func() string // plain functions, not ports
	now    func() time.Time
}

func NewOrderService(orders OrderRepository, newID func() string, now func() time.Time) *OrderService {
	return &OrderService{orders: orders, newID: newID, now: now}
}

func (s *OrderService) Place(ctx context.Context, customerID string, totalCents int64) (domain.Order, error) {
	o, err := domain.NewOrder(s.newID(), customerID, totalCents, s.now())
	if err != nil {
		return domain.Order{}, err
	}
	if err := s.orders.Save(ctx, o); err != nil {
		return domain.Order{}, fmt.Errorf("save order: %w", err)
	}
	return o, nil
}

func (s *OrderService) Get(ctx context.Context, id string) (domain.Order, error) {
	return s.orders.FindByID(ctx, id)
}
```

## Driven adapter: row struct, mapping, driver-error translation

```go
// internal/adapters/repository/order.go
package repository

import (
	"context"
	"database/sql"
	"errors"
	"fmt"
	"time"

	"example.com/service/internal/core/domain"
)

type OrderRepo struct{ db *sql.DB }

func NewOrderRepo(db *sql.DB) *OrderRepo { return &OrderRepo{db: db} }

type orderRow struct {
	id, customerID string
	totalCents     int64
	createdAt      time.Time
}

func (r orderRow) toDomain() domain.Order {
	return domain.Order{ID: r.id, CustomerID: r.customerID, TotalCents: r.totalCents, CreatedAt: r.createdAt}
}

func (r *OrderRepo) Save(ctx context.Context, o domain.Order) error {
	_, err := r.db.ExecContext(ctx,
		`INSERT INTO orders (id, customer_id, total_cents, created_at) VALUES ($1, $2, $3, $4)`,
		o.ID, o.CustomerID, o.TotalCents, o.CreatedAt)
	if err != nil {
		return fmt.Errorf("insert order: %w", err)
	}
	return nil
}

func (r *OrderRepo) FindByID(ctx context.Context, id string) (domain.Order, error) {
	var row orderRow
	err := r.db.QueryRowContext(ctx,
		`SELECT id, customer_id, total_cents, created_at FROM orders WHERE id = $1`, id).
		Scan(&row.id, &row.customerID, &row.totalCents, &row.createdAt)
	if errors.Is(err, sql.ErrNoRows) {
		return domain.Order{}, fmt.Errorf("order %q: %w", id, domain.ErrNotFound)
	}
	if err != nil {
		return domain.Order{}, fmt.Errorf("select order: %w", err)
	}
	return row.toDomain(), nil
}
```

Other driver errors are wrapped for logging only. The core must never match on them. If the core needs to react to one (a unique violation, for example), translate it to a domain error here.

## Driving adapter: DTOs and error-to-status mapping

```go
// internal/adapters/handler/order.go
package handler

import (
	"encoding/json"
	"errors"
	"log/slog"
	"net/http"

	"example.com/service/internal/core/domain"
	"example.com/service/internal/core/services"
)

type OrderHandler struct{ svc *services.OrderService }

func NewOrderHandler(svc *services.OrderService) *OrderHandler { return &OrderHandler{svc: svc} }

func (h *OrderHandler) Register(mux *http.ServeMux) {
	mux.HandleFunc("POST /orders", h.place)
	mux.HandleFunc("GET /orders/{id}", h.get)
}

type placeOrderRequest struct {
	CustomerID string `json:"customer_id"`
	TotalCents int64  `json:"total_cents"`
}

type orderResponse struct {
	ID         string `json:"id"`
	CustomerID string `json:"customer_id"`
	TotalCents int64  `json:"total_cents"`
}

func toResponse(o domain.Order) orderResponse {
	return orderResponse{ID: o.ID, CustomerID: o.CustomerID, TotalCents: o.TotalCents}
}

func (h *OrderHandler) place(w http.ResponseWriter, r *http.Request) {
	var req placeOrderRequest
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		http.Error(w, "malformed JSON", http.StatusBadRequest)
		return
	}
	o, err := h.svc.Place(r.Context(), req.CustomerID, req.TotalCents)
	if err != nil {
		writeError(w, r, err)
		return
	}
	writeJSON(w, http.StatusCreated, toResponse(o))
}

func (h *OrderHandler) get(w http.ResponseWriter, r *http.Request) {
	o, err := h.svc.Get(r.Context(), r.PathValue("id"))
	if err != nil {
		writeError(w, r, err)
		return
	}
	writeJSON(w, http.StatusOK, toResponse(o))
}

func writeError(w http.ResponseWriter, r *http.Request, err error) {
	switch {
	case errors.Is(err, domain.ErrInvalidInput):
		http.Error(w, err.Error(), http.StatusBadRequest)
	case errors.Is(err, domain.ErrNotFound):
		http.Error(w, "not found", http.StatusNotFound)
	default:
		slog.ErrorContext(r.Context(), "request failed", "error", err)
		http.Error(w, "internal error", http.StatusInternalServerError)
	}
}

func writeJSON(w http.ResponseWriter, status int, v any) {
	w.Header().Set("Content-Type", "application/json")
	w.WriteHeader(status)
	_ = json.NewEncoder(w).Encode(v) // status already sent; nothing left to report
}
```

## Composition root: the only place that knows every concrete type

```go
// internal/app/app.go
package app

import (
	"database/sql"
	"net/http"
	"time"

	"github.com/google/uuid"

	"example.com/service/internal/adapters/handler"
	"example.com/service/internal/adapters/repository"
	"example.com/service/internal/core/services"
)

// NewHTTPHandler is called by cmd/api/main.go and by the E2E suite.
func NewHTTPHandler(db *sql.DB) http.Handler {
	orders := services.NewOrderService(repository.NewOrderRepo(db), uuid.NewString, time.Now)

	mux := http.NewServeMux()
	handler.NewOrderHandler(orders).Register(mux)
	return mux
}
```

## Core test: a fake driven adapter, no database

```go
// internal/core/services/order_test.go
package services_test

import (
	"context"
	"errors"
	"testing"
	"time"

	"example.com/service/internal/core/domain"
	"example.com/service/internal/core/services"
)

type fakeOrders map[string]domain.Order

func (f fakeOrders) Save(_ context.Context, o domain.Order) error {
	f[o.ID] = o
	return nil
}

func (f fakeOrders) FindByID(_ context.Context, id string) (domain.Order, error) {
	o, ok := f[id]
	if !ok {
		return domain.Order{}, domain.ErrNotFound
	}
	return o, nil
}

func TestPlace(t *testing.T) {
	now := time.Date(2026, 1, 2, 3, 4, 5, 0, time.UTC)
	repo := fakeOrders{}
	svc := services.NewOrderService(repo, func() string { return "o-1" }, func() time.Time { return now })

	if _, err := svc.Place(context.Background(), "c-1", 500); err != nil {
		t.Fatal(err)
	}
	want := domain.Order{ID: "o-1", CustomerID: "c-1", TotalCents: 500, CreatedAt: now}
	if repo["o-1"] != want {
		t.Fatalf("saved %+v, want %+v", repo["o-1"], want)
	}

	if _, err := svc.Place(context.Background(), "c-1", 0); !errors.Is(err, domain.ErrInvalidInput) {
		t.Fatalf("got %v, want ErrInvalidInput", err)
	}
}
```
