# Go Example: Transactor Port

Use this when one use case must update two or more repositories atomically. A single repository method that needs several statements can open its own transaction internally and does not need this port.

The core says *what* must be atomic. The persistence adapter decides *how*, carrying the transaction in `context.Context` so `*sql.Tx` never appears in a port.

## Core: port and use case

```go
// internal/core/services/checkout.go
package services

import (
	"context"
	"fmt"

	"example.com/service/internal/core/domain"
)

// Transactor runs fn atomically: commit if it returns nil, otherwise roll back.
// Repositories take part only when called with the ctx passed to fn.
type Transactor interface {
	WithinTx(ctx context.Context, fn func(ctx context.Context) error) error
}

type OrderSaver interface {
	Save(ctx context.Context, o domain.Order) error
}

type StockRepository interface {
	// Reserve returns domain.ErrOutOfStock when fewer than qty units remain.
	Reserve(ctx context.Context, sku string, qty int) error
}

type CheckoutService struct {
	tx     Transactor
	orders OrderSaver
	stock  StockRepository
}

func NewCheckoutService(tx Transactor, orders OrderSaver, stock StockRepository) *CheckoutService {
	return &CheckoutService{tx: tx, orders: orders, stock: stock}
}

func (s *CheckoutService) Checkout(ctx context.Context, o domain.Order, sku string, qty int) error {
	if qty <= 0 {
		return fmt.Errorf("%w: quantity must be positive", domain.ErrInvalidInput)
	}
	return s.tx.WithinTx(ctx, func(ctx context.Context) error { // shadow ctx on purpose
		if err := s.stock.Reserve(ctx, sku, qty); err != nil {
			return fmt.Errorf("reserve stock: %w", err)
		}
		return s.orders.Save(ctx, o)
	})
}
```

```go
// internal/core/domain/stock.go
package domain

import "errors"

var ErrOutOfStock = errors.New("out of stock")
```

## Persistence adapter: transaction propagation

```go
// internal/adapters/repository/tx.go
package repository

import (
	"context"
	"database/sql"
	"fmt"
)

type txKey struct{}

// querier is the subset shared by *sql.DB and *sql.Tx.
type querier interface {
	ExecContext(ctx context.Context, query string, args ...any) (sql.Result, error)
	QueryRowContext(ctx context.Context, query string, args ...any) *sql.Row
}

// conn returns the transaction in ctx, or db when there is none.
func conn(ctx context.Context, db *sql.DB) querier {
	if tx, ok := ctx.Value(txKey{}).(*sql.Tx); ok {
		return tx
	}
	return db
}

type Transactor struct{ db *sql.DB }

func NewTransactor(db *sql.DB) *Transactor { return &Transactor{db: db} }

func (t *Transactor) WithinTx(ctx context.Context, fn func(ctx context.Context) error) error {
	if _, ok := ctx.Value(txKey{}).(*sql.Tx); ok {
		return fn(ctx) // join the outer transaction, which owns commit and rollback
	}
	tx, err := t.db.BeginTx(ctx, nil)
	if err != nil {
		return fmt.Errorf("begin tx: %w", err)
	}
	defer tx.Rollback() // no-op after commit; also covers panics

	if err := fn(context.WithValue(ctx, txKey{}, tx)); err != nil {
		return err
	}
	if err := tx.Commit(); err != nil {
		return fmt.Errorf("commit tx: %w", err)
	}
	return nil
}
```

```go
// internal/adapters/repository/stock.go
package repository

import (
	"context"
	"database/sql"
	"fmt"

	"example.com/service/internal/core/domain"
)

type StockRepo struct{ db *sql.DB }

func NewStockRepo(db *sql.DB) *StockRepo { return &StockRepo{db: db} }

func (r *StockRepo) Reserve(ctx context.Context, sku string, qty int) error {
	res, err := conn(ctx, r.db).ExecContext(ctx,
		`UPDATE stock SET available = available - $1 WHERE sku = $2 AND available >= $1`, qty, sku)
	if err != nil {
		return fmt.Errorf("reserve stock: %w", err)
	}
	n, err := res.RowsAffected()
	if err != nil {
		return fmt.Errorf("reserve stock: %w", err)
	}
	if n == 0 {
		return domain.ErrOutOfStock
	}
	return nil
}
```

Every repository that may join a transaction must use `conn(ctx, r.db)`. In the `OrderRepo` from [go-slice.md](go-slice.md), replace `r.db.ExecContext` and `r.db.QueryRowContext` with `conn(ctx, r.db).ExecContext` and `conn(ctx, r.db).QueryRowContext`.

## Pitfalls

- **Using the outer `ctx` inside `fn`:** the call silently runs outside the transaction. Name the parameter `ctx` so it shadows the outer one.
- **Calling `r.db` directly:** the same silent failure. Cover it with an adapter test against a real database that forces the second write to fail and checks that the first was rolled back.
- **Remote calls inside `fn`:** a payment or HTTP call holds locks open and cannot be rolled back. Make it outside the transaction, or write an outbox row inside it.
- **Goroutines inside `fn`:** a `*sql.Tx` uses one connection. Keep the work sequential.
- **Fakes:** in core unit tests, a fake `WithinTx` that just calls `fn(ctx)` is enough. It does not prove atomicity; the adapter test does.
