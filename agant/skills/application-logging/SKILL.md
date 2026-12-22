---
name: application-logging
description: Standard for application logs - what to log, which level to use, required fields, and what must never be logged. Use this skill whenever writing or changing backend code that logs, handles errors, calls another service or database, consumes or produces Kafka messages, or runs a batch job, even if the user never mentions logging. Also use it when asked to add, review, clean up or reduce logs, fix noisy ERROR alerts, choose a log level, set up JSON logging, mask sensitive data in logs, or add trace IDs. Covers Java/Spring Boot and Go.
---

# Application logging

A log line should let an on-call engineer diagnose a problem without opening the code. Log events and decisions, not a trace of execution.

## Workflow

1. **Look at the project first.** Find the logger, its configuration, existing field names and any masking. Extend these; do not add a second logging library or rename fields that dashboards may depend on. If the project's convention conflicts with this skill, follow the project and mention the conflict. The exception is sensitive data: never log it, whatever the convention.
2. **Read the reference for the language** when configuring logging or if unsure of the API:
   - Java / Spring Boot: `references/java-spring.md`
   - Go: `references/go.md`
3. **Place logs at boundaries** (see "What to log"), choose levels, add fields.
4. **Run the checklist** at the end against the diff.

Stay in scope. When the task is a feature or bug fix, apply this to the code being touched and report other logging problems rather than rewriting them.

## Choose the level

Ask in order and stop at the first yes:

1. Did an operation fail in a way someone must act on? -> **ERROR**
2. Was it unexpected, but handled or degraded (retry worked, fallback used, resource nearly full)? -> **WARN**
3. Is it a significant business or lifecycle event? -> **INFO**
4. Does it only help a developer investigate? -> **DEBUG**
5. Is it step-by-step detail? -> **TRACE**

DEBUG and TRACE are off in production by default.

Expected outcomes are not errors, because alerts run on ERROR and false ones teach people to ignore it:

| Situation | Level |
|---|---|
| Validation failure, wrong OTP, insufficient balance, not found | INFO |
| Attempt 1 of 3 failed, will retry | DEBUG, or WARN if retries are rare |
| Succeeded after retrying | WARN |
| All retries exhausted, operation lost or needs repair | ERROR |
| Dependency down, fallback served the request | WARN |
| Message sent to the dead-letter topic | ERROR |
| Client disconnected or cancelled | INFO or DEBUG |
| Required config missing at startup | ERROR, then exit |

## What to log

| Boundary | Fields |
|---|---|
| Inbound request (one line, on completion) | method, route template, status, duration_ms |
| Outbound HTTP or gRPC call | target, operation, status, duration_ms, attempt |
| Database | failures and slow queries only: operation, duration_ms |
| State change | entity ID, from, to, reason |
| Kafka consume or produce failure | topic, partition, offset, consumer group, attempt |
| Batch job | start; end with processed, failed, skipped, duration_ms |
| Lifecycle | version, profile, non-secret config, shutdown reason |
| Security | login failure, permission denial, admin action |

Use the route template (`/loans/{id}`), not the raw URL: raw URLs can carry personal data and cannot be grouped.

Check whether middleware, a filter or an interceptor already logs a boundary before adding a line there.

Skip: method entry and exit, health checks, one INFO line per loop item (log a summary), and anything a metric already counts.

## Fields

- **Every line, from configuration:** timestamp (ISO 8601 with offset), level, service, version, environment, trace_id, span_id. Set these once; do not add them at call sites.
- **At the call site:** `event`, business IDs, and context such as duration_ms.
- **On failure:** also `error_code`, and the exception object itself so that type and stack trace survive.

`event` is stable, lowercase and dotted: `<domain>.<object>.<outcome>`, for example `payment.posting.failed`. Keep the message constant and put variables in fields, so logs can be grouped and queried.

### Field names and types

- **snake_case**, unless the project or format already uses another style (ECS uses dotted names; keep it).
- **Units in the name:** `duration_ms`, `size_bytes`, `amount_minor`. Never a bare `duration` or `timeout`.
- **One type per key, across all services.** IDs are always strings, even when numeric; counts and durations are always numbers. Log stores such as Elasticsearch and OpenSearch fix a field's type from the first value they see, and later lines with a different type are rejected or lose the field. That fails silently, often in a different service from the one that caused it.
- **Reuse existing names.** Before adding `customer_id`, check whether the project already logs `cust_id` or `customerId`. A second name for the same thing breaks queries that join across services.
- **No dynamic keys** such as `"loan_" + id`. Each distinct key becomes a new field in the index mapping, and enough of them hit the field limit.

## Never log

- Passwords, PINs, OTPs, tokens, API keys, session IDs, `Authorization` or `Cookie` headers, private keys, connection strings containing credentials
- Card numbers in full; CVV or track data in any form
- National ID, phone, email, full name, address, date of birth or bank account number, unless masked
- Whole request, response, DTO, entity or message payload objects. They leak fields added later by someone who never saw the log line.

Log chosen fields by name. Prefer an internal ID over masked personal data. Exception messages may embed user input or SQL values, so check what an exception carries before logging it.

Masking in the logging library is a safety net, not permission to pass sensitive values in.

## Handling errors

Log an exception **once**, where it is handled. Either log it or rethrow it, not both; otherwise one failure becomes several stack traces and inflated alert counts. When rethrowing, add context to the exception and keep its cause.

The handling point is usually the global exception handler, the consumer's error handler, the job runner, or the place that chooses a fallback.

## Other rules

- **Trace context** must cross HTTP calls, Kafka headers and async boundaries. Check thread pools and goroutines, where it is commonly lost.
- **Untrusted input** goes in structured fields with a length limit, never concatenated into the message, to prevent log injection.
- **Cost:** guard expensive DEBUG arguments. Sample or rate-limit repetitive lines, but never sample ERROR.
- **Audit logs** are separate: own destination, retention and access control, never sampled. Do not treat an INFO line as an audit record. If a change needs an audit trail and none exists, tell the user.
- **Counts and latency** belong in metrics. Do not build alerts by parsing messages.

## Reviewing existing logs

Find candidates, then read each in context, since these patterns produce false positives:

```bash
# Direct printing
rg -n 'System\.(out|err)\.|printStackTrace\(|fmt\.Print(ln|f)?\(' -g '*.java' -g '*.go'
# String building in log calls
rg -ni '\b(s?log|logger)\.(trace|debug|info|warn|error)(context|f)?\(.*("\s*\+|String\.format|fmt\.Sprintf)' -g '*.java' -g '*.go'
# Stack trace possibly lost
rg -ni '\blog(ger)?\.(warn|error)\(.*getMessage\(\)' -g '*.java'
# Possible sensitive data
rg -ni '\b(s?log|logger)\.\w+\(.*(password|passwd|secret|token|otp|\bpin\b|cvv|card_?(no|num)|citizen|national_?id|authorization|payload|request\b|response\b)' -g '*.java' -g '*.go'
```

Multi-line calls escape these patterns, so also read catch blocks and `if err != nil` branches in the files under review.

Report findings in this order, each with file:line, the problem and the fix:

1. **Sensitive data exposure.** Say that already-written logs may need purging and exposed secrets rotating.
2. **Missing or misleading:** swallowed exceptions, lost stack traces, wrong ERROR level
3. **Duplicates and noise**
4. **Consistency:** fields, event names, message format

Warn the user before changing a level, event name or field that alerts or dashboards may use.

## Checklist

- [ ] Nothing sensitive, and no whole objects or payloads
- [ ] Every ERROR needs someone to act
- [ ] Each failure logged once, with its cause and stack trace
- [ ] Constant message, stable `event`, variables in fields
- [ ] Field names reuse existing ones, carry units, and keep one type per key
- [ ] Enough IDs to find the affected record
- [ ] Trace context survives async and Kafka boundaries
- [ ] No per-item INFO in loops
