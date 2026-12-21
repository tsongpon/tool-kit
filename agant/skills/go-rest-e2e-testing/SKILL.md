---
name: go-rest-e2e-testing
description: Build fast, reliable, parallel-safe end-to-end (E2E) integration tests for Go backend REST APIs using standard testing, net/http/httptest, real SQL migrations, and testcontainers-go.
---

# Go Backend REST API E2E Integration Testing

Use this skill whenever scaffolding, writing, refactoring, or debugging end-to-end (E2E) integration tests for a Go REST API service.

## Core Principles

1. **Test the real application wiring:** Exercise the production router, middleware chain (auth, validation, logging, panic recovery), domain services, and real SQL/cache repositories—never mock internal Go interfaces in E2E suites.
2. **Isolate E2E suites from fast unit tests:** Gate Docker-backed E2E files behind `//go:build e2e` under `tests/e2e` so inner-loop `go test ./...` stays sub-second and Docker-free.
3. **Ephemeral real infrastructure via `testcontainers-go`:** Spin up real dependencies (PostgreSQL, MySQL, Redis, Kafka, etc.) once per package in `TestMain`, apply production SQL migrations, and share the connection pool across parallel tests.
4. **Mock only external third-party boundaries over HTTP:** Replace third-party SaaS APIs (Stripe, SendGrid, OAuth JWKS, webhooks) with local `httptest.NewServer` fakes injected via configurable base URLs—never via internal Go mocks.
5. **Parallel-by-default data isolation:** Design every test to run safely with `t.Parallel()` by generating unique per-test IDs, emails, tenants, and idempotency keys rather than truncating shared tables mid-run.

---

## Recommended Repository Structure

Ensure the application exposes a reusable HTTP constructor (e.g., `internal/app`) so `cmd/api/main.go` and `tests/e2e` run identical routing and middleware:

```text
.
├── cmd/api/
│   └── main.go              # Thin entrypoint calling internal/app
├── internal/
│   ├── app/
│   │   ├── server.go        # Exports NewHTTPHandler(cfg/deps) http.Handler
│   │   └── migrations.go    # Exports RunMigrations(db, dir) error
│   ├── domain/
│   └── adapters/
├── migrations/              # Production SQL migrations (*.up.sql / *.sql)
└── tests/
    └── e2e/
        ├── main_test.go     # //go:build e2e - TestMain, Testcontainers, migrations
        ├── helpers_test.go  # //go:build e2e - JSON request builders, JWT helpers, assertions
        └── orders_test.go   # //go:build e2e - Multi-step REST workflow tests
```

---

## Implementation Workflow

### Step 1: Expose Production Wiring (`internal/app`)

If router and repository initialization are trapped inside `cmd/api/main.go`, extract them into an importable package (such as `internal/app`) before writing tests:

- Accept configuration (DB connection pool, JWT secret/public key, external API base URLs) explicitly via a struct.
- Return an `http.Handler` (compatible with both `http.Server` in `main.go` and `httptest.NewServer` in tests).

### Step 2: Boot Infrastructure Once in `TestMain` (`tests/e2e/main_test.go`)

Always place `//go:build e2e` at line 1 followed by a blank line. Start containers once per test binary, wait properly for readiness, run real SQL migrations, and clean up explicitly before `os.Exit`:

```go
//go:build e2e

package e2e_test

import (
	"context"
	"database/sql"
	"fmt"
	"log"
	"net/http/httptest"
	"os"
	"testing"
	"time"

	_ "github.com/jackc/pgx/v5/stdlib"
	"github.com/testcontainers/testcontainers-go"
	"github.com/testcontainers/testcontainers-go/modules/postgres"
	"github.com/testcontainers/testcontainers-go/wait"

	"example.com/service/internal/app"
)

var (
	testServer *httptest.Server
	testDB     *sql.DB
)

func TestMain(m *testing.M) {
	code, err := runTestMain(m)
	if err != nil {
		log.Printf("e2e suite setup failed: %v", err)
		os.Exit(1)
	}
	os.Exit(code)
}

func runTestMain(m *testing.M) (int, error) {
	ctx := context.Background()

	pgContainer, err := postgres.Run(ctx,
		"postgres:16-alpine",
		postgres.WithDatabase("app_e2e"),
		postgres.WithUsername("e2e_user"),
		postgres.WithPassword("e2e_pass"),
		testcontainers.WithWaitStrategy(
			wait.ForLog("database system is ready to accept connections").
				WithOccurrence(2).
				WithStartupTimeout(30*time.Second),
		),
	)
	if err != nil {
		return 1, fmt.Errorf("start postgres container: %w", err)
	}
	defer func() { _ = pgContainer.Terminate(ctx) }()

	dsn, err := pgContainer.ConnectionString(ctx, "sslmode=disable")
	if err != nil {
		return 1, fmt.Errorf("postgres connection string: %w", err)
	}

	testDB, err = sql.Open("pgx", dsn)
	if err != nil {
		return 1, fmt.Errorf("open db: %w", err)
	}
	defer func() { _ = testDB.Close() }()

	if err := app.RunMigrations(testDB, "../../migrations"); err != nil {
		return 1, fmt.Errorf("run migrations: %w", err)
	}

	handler, err := app.NewHTTPHandler(app.Config{
		DB:        testDB,
		JWTSecret: "e2e-test-hmac-secret-32-bytes-min",
	})
	if err != nil {
		return 1, fmt.Errorf("build http handler: %w", err)
	}

	testServer = httptest.NewServer(handler)
	defer testServer.Close()

	return m.Run(), nil
}
```

> **Critical `defer` rule:** Wrap setup and `m.Run()` in a helper function (`runTestMain`) returning `(int, error)` before calling `os.Exit(code)`. Calling `os.Exit` directly inside `TestMain` skips `defer` statements and leaks Docker containers or connections if Ryuk is disabled.

### Step 3: Build Reusable Request & Auth Helpers (`tests/e2e/helpers_test.go`)

Mark all helper functions with `t.Helper()` so failure line numbers point to the failing spec step:

```go
//go:build e2e

package e2e_test

import (
	"bytes"
	"context"
	"encoding/json"
	"io"
	"net/http"
	"testing"
	"time"

	"github.com/stretchr/testify/require"
)

type apiRequest struct {
	Method  string
	Path    string
	Token   string
	Headers map[string]string
	Body    any
}

func doJSON[T any](t *testing.T, reqSpec apiRequest, wantStatus int) T {
	t.Helper()

	ctx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
	defer cancel()

	var bodyReader io.Reader
	if reqSpec.Body != nil {
		raw, err := json.Marshal(reqSpec.Body)
		require.NoError(t, err, "marshal request body")
		bodyReader = bytes.NewReader(raw)
	}

	req, err := http.NewRequestWithContext(ctx, reqSpec.Method, testServer.URL+reqSpec.Path, bodyReader)
	require.NoError(t, err, "build http request")

	if reqSpec.Body != nil {
		req.Header.Set("Content-Type", "application/json")
	}
	req.Header.Set("Accept", "application/json")
	if reqSpec.Token != "" {
		req.Header.Set("Authorization", "Bearer "+reqSpec.Token)
	}
	for k, v := range reqSpec.Headers {
		req.Header.Set(k, v)
	}

	resp, err := testServer.Client().Do(req)
	require.NoError(t, err, "execute http request")
	defer resp.Body.Close()

	rawResp, err := io.ReadAll(resp.Body)
	require.NoError(t, err, "read response body")
	require.Equalf(t, wantStatus, resp.StatusCode, "unexpected status for %s %s; body=%s", reqSpec.Method, reqSpec.Path, string(rawResp))

	var out T
	if len(rawResp) > 0 && wantStatus != http.StatusNoContent {
		require.NoErrorf(t, json.Unmarshal(rawResp, &out), "decode response JSON: %s", string(rawResp))
	}
	return out
}
```

### Step 4: Write Multi-Step Black-Box Workflow Specs (`tests/e2e/*_test.go`)

Verify complete business lifecycles across HTTP endpoints (`POST` -> `GET` -> `PATCH` -> error/auth checks), asserting both HTTP contracts and critical database/outbox side effects when relevant:

```go
//go:build e2e

package e2e_test

import (
	"net/http"
	"testing"

	"github.com/google/uuid"
	"github.com/stretchr/testify/assert"
	"github.com/stretchr/testify/require"
)

func TestOrders_CreateFetchAndUnauthorizedGuard(t *testing.T) {
	t.Parallel()

	userA := uuid.NewString()
	userB := uuid.NewString()
	tokenA := issueTestJWT(t, userA)
	tokenB := issueTestJWT(t, userB)

	type createOrderResp struct {
		ID     string `json:"id"`
		Status string `json:"status"`
		Total  int64  `json:"total_cents"`
	}

	// 1. Create order over HTTP
	created := doJSON[createOrderResp](t, apiRequest{
		Method: http.MethodPost,
		Path:   "/api/v1/orders",
		Token:  tokenA,
		Headers: map[string]string{
			"Idempotency-Key": uuid.NewString(),
		},
		Body: map[string]any{
			"sku":      "SKU-" + uuid.NewString(),
			"quantity": 2,
		},
	}, http.StatusCreated)

	require.NotEmpty(t, created.ID)
	assert.Equal(t, "PENDING", created.Status)

	// 2. Fetch persisted resource as owner
	fetched := doJSON[createOrderResp](t, apiRequest{
		Method: http.MethodGet,
		Path:   "/api/v1/orders/" + created.ID,
		Token:  tokenA,
	}, http.StatusOK)
	assert.Equal(t, created.ID, fetched.ID)

	// 3. Verify tenant/user isolation (User B cannot read User A's order)
	_ = doJSON[map[string]any](t, apiRequest{
		Method: http.MethodGet,
		Path:   "/api/v1/orders/" + created.ID,
		Token:  tokenB,
	}, http.StatusNotFound)
}
```

### Step 5: Faking External Third-Party HTTP Boundaries

When an endpoint calls a third-party HTTP API (e.g., payment gateway or webhook receiver):

1. Spin up an `httptest.NewServer` stub simulating the external vendor's HTTP contract (200 success, 422 decline, or 503 outage).
2. If tests run in parallel against a shared `testServer` and need different vendor responses, either:
   - Differentiate stub behavior by request payload/header (e.g., `sku` or `customer_id` triggers a specific response in a shared fake server), **or**
   - Instantiate a lightweight per-test `httptest.NewServer(handler)` sharing the existing `testDB` pool so only that subtest points to the failing vendor stub.

---

## Anti-Patterns to Avoid

- **No `time.Sleep` for async assertions:** When verifying background workers, outbox processors, or Kafka/Redis consumers, use `require.EventuallyWithT(t, func(c *assert.CollectT) { ... }, 5*time.Second, 50*time.Millisecond)` instead of fixed sleeps.
- **No table `TRUNCATE` inside `t.Parallel()` tests:** Truncating tables while sibling goroutines execute requests causes random `404` and foreign-key flakes. Use unique UUIDs/emails per test.
- **No `wait.ForListeningPort` alone on Postgres:** Official Postgres images restart once after initial `initdb`. Always wait for `"database system is ready to accept connections"` with `.WithOccurrence(2)` (or combine log + port check).
- **No hardcoded host ports:** Never bind containers or HTTP test servers to fixed ports like `:5432` or `:8080`; let `testcontainers-go` and `httptest.NewServer` allocate ephemeral ports so CI jobs and local dev servers never collide.
- **No unclosed `resp.Body` or missing request timeouts:** Always attach a `context.WithTimeout` to outbound `http.NewRequestWithContext` calls and `defer resp.Body.Close()`.

---

## Verification Checklist

Run these commands after creating or updating Go E2E tests and confirm all pass before finishing:

1. **Verify fast unit suite stays isolated (no Docker required):**
   ```bash
   go test ./...
   ```
2. **Compile & typecheck E2E suite cleanly:**
   ```bash
   go test -tags=e2e -run=^$ ./tests/e2e/...
   ```
3. **Run E2E suite with the race detector enabled (bypassing test cache):**
   ```bash
   go test -v -race -count=1 -tags=e2e ./tests/e2e/...
   ```
4. **Verify parallel repeatability (catch state leaks / flakiness):**
   ```bash
   go test -race -count=3 -tags=e2e ./tests/e2e/...
   ```
