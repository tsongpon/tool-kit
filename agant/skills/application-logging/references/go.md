# Go

Use the standard `log/slog` (Go 1.21+) unless the project already uses zap or zerolog. In that case keep it and apply the same fields and levels.

## Setup

```go
package logging

import (
	"context"
	"io"
	"log/slog"
	"strings"

	"go.opentelemetry.io/otel/trace"
)

// Level can be changed at runtime with Level.Set(slog.LevelDebug).
var Level = new(slog.LevelVar) // defaults to INFO

// Keys are normalised first, so "X-Api-Key", "apiKey" and "api_key" all match.
// Short words match exactly; substring matching would hit "shipping" or "spinner".
var sensitiveExact = map[string]bool{"pin": true, "otp": true, "cvv": true, "cvc": true, "pan": true}

var sensitiveParts = []string{
	"password", "passwd", "secret", "token", "apikey", "authorization",
	"cookie", "session", "privatekey", "cardnumber", "nationalid", "citizenid",
}

var separators = strings.NewReplacer("_", "", "-", "", ".", "")

func normalise(k string) string {
	return separators.Replace(strings.ToLower(k))
}

func isSensitive(key string) bool {
	k := normalise(key)
	if sensitiveExact[k] {
		return true
	}
	for _, p := range sensitiveParts {
		if strings.Contains(k, p) {
			return true
		}
	}
	return false
}

func redact(_ []string, a slog.Attr) slog.Attr {
	if isSensitive(a.Key) { // slog calls this for each leaf attr, including inside groups
		return slog.String(a.Key, "[REDACTED]")
	}
	return a
}

type traceHandler struct{ slog.Handler }

func (h traceHandler) Handle(ctx context.Context, r slog.Record) error {
	if sc := trace.SpanContextFromContext(ctx); sc.IsValid() {
		r.AddAttrs(
			slog.String("trace_id", sc.TraceID().String()),
			slog.String("span_id", sc.SpanID().String()),
		)
	}
	return h.Handler.Handle(ctx, r)
}

// Without these two, logger.With(...) would silently drop the trace wrapper.
func (h traceHandler) WithAttrs(as []slog.Attr) slog.Handler {
	return traceHandler{h.Handler.WithAttrs(as)}
}

func (h traceHandler) WithGroup(name string) slog.Handler {
	return traceHandler{h.Handler.WithGroup(name)}
}

func New(w io.Writer, service, version, env string) *slog.Logger {
	h := slog.NewJSONHandler(w, &slog.HandlerOptions{Level: Level, ReplaceAttr: redact})
	return slog.New(traceHandler{h}).With(
		"service", service, "version", version, "environment", env)
}
```

Redaction works on attribute keys only. It cannot see inside a struct passed as a value or text in the message, so still log individual fields.

Matching on key fragments over-redacts a few harmless keys such as `token_type`. That is the safe direction; add an allow-list only if it hides something needed.

`trace_id` and `span_id` are added at the record, so after `logger.WithGroup("x")` they land inside `x`. Prefer `With` over `WithGroup` on request loggers, or move the trace attributes up in a custom handler.

Call `slog.SetDefault(logger)` at startup so libraries using the standard `log` package also write JSON through this handler.

## Call sites

```go
logger.LogAttrs(ctx, slog.LevelError, "payment posting failed after retries",
	slog.String("event", "payment.posting.failed"),
	slog.String("payment_id", paymentID),
	slog.String("error_code", "CORE_TIMEOUT"),
	slog.Int("attempts", attempts),
	slog.Any("error", err),
)
```

- Use the context variants (`InfoContext`, `ErrorContext`, `LogAttrs`). Plain `Info` and `Error` have no request context, so the trace ID is missing.
- `LogAttrs` also prevents mismatched key-value pairs. If the project uses the loose style, enable the `sloglint` linter.
- Pass the logger as a dependency; use `logger.With(...)` for fields shared by an operation.

## Errors

Wrap on the way up and log at the top:

```go
if err := repo.Save(ctx, loan); err != nil {
	return fmt.Errorf("save loan %s: %w", loan.ID, err) // no log here
}
```

Go errors carry no stack trace, so the wrapping text is what locates the failure. Make each wrap say what was attempted.

Treat `context.Canceled` separately at the boundary: a client that went away is not an ERROR. `context.DeadlineExceeded` usually is a real timeout.

Recover panics in HTTP middleware and long-running goroutines, and log them at ERROR with `debug.Stack()`.

## Goroutines and Kafka

- Work that outlives the request: use `context.WithoutCancel(ctx)` (Go 1.21+), which keeps the trace values but not the cancellation.
- Kafka: inject and extract trace context through message headers using the OpenTelemetry propagator, unless the client's instrumentation already does.

## Types holding sensitive data

```go
type CardNumber string

func (c CardNumber) LogValue() slog.Value {
	if len(c) < 13 {
		return slog.StringValue("[REDACTED]")
	}
	return slog.StringValue("****" + string(c[len(c)-4:]))
}
```

`LogValue` applies when the value is itself a log attribute, not when it is a field inside a logged struct. Add `String()` too if the value might be formatted with `fmt`.

## Testing

Assert on the JSON, not the text. Log a fake secret and check it is redacted:

```go
func TestSecretsAreRedacted(t *testing.T) {
	var buf bytes.Buffer
	logger := logging.New(&buf, "svc", "test", "test")

	logger.LogAttrs(context.Background(), slog.LevelInfo, "login attempted",
		slog.String("user_id", "u-1"), slog.String("X-Api-Key", "sk-fake-123"))

	if strings.Contains(buf.String(), "sk-fake-123") {
		t.Fatalf("secret leaked: %s", buf.String())
	}
	var line map[string]any
	if err := json.Unmarshal(buf.Bytes(), &line); err != nil {
		t.Fatalf("not one JSON object per line: %v", err)
	}
}
```

When writing a custom `slog.Handler`, run it through `testing/slogtest` to check it follows the handler contract.
