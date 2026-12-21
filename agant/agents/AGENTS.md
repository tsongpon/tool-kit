# AGENTS.md

Standing engineering rules for AI coding agents working in this repository.
Operating model: **Human Navigator, Agent Driver.** The human owns intent,
scope, architecture, and final acceptance; you draft narrow, verifiable changes.
When a task requires a multi-step procedure (e.g., migrations, E2E suites, releases, audits),
check for a matching skill under `.agents/skills/` rather than guessing.

## 1. Navigator-Driver Pairing & XP Guardrails
- **Human is Navigator:** Treat the user's prompt and approved plan as the navigation route. Do not expand scope, invent product requirements, or pivot architecture on your own.
- **Test fencing (strict):** Never edit, weaken, skip, or delete *existing* tests (unit, contract, or E2E) to make a suite pass without explicit human approval. Adding *new* tests for requested behavior is expected during Red—modifying existing assertions is not.
- **Red-Green-Refactor discipline:**
  - During **Red**, add failing tests (unit, adapter, and E2E when end-to-end validation applies) that specify the requested behavior.
  - During **Green**, write the minimum production code needed to pass; do not touch test assertions unless instructed.
  - During **Refactor**, keep behavior identical and tests green; do not mix feature additions into cleanup commits.
- **Small vertical slices:** Scope changes to one behavior, port, or adapter at a time. Revert and report blockers instead of writing broad workarounds.
- **No silent fallbacks:** Never swallow errors, hardcode stub responses in production paths, or add unrequested retry/caching layers.

## 2. Simple Design (YAGNI)
- Prefer the simplest design that satisfies current tests and explicit navigator instructions.
- Do not introduce speculative abstractions, extra interfaces, config flags, or generic helpers for a single call site.
- Remove dead code, unused imports, and debug artifacts you introduced before finishing.

## 3. Architectural Boundaries (Hexagonal / Ports & Adapters)
- Follow the `hexagonal-architecture` skill (`.agents/skills/hexagonal-architecture/SKILL.md`) when scaffolding services, adding ports/adapters, refactoring layer dependencies, or auditing boundaries.
- **Inward dependencies only:** Core packages (`domain`, `ports`, `services`/`usecases`) must not import web frameworks, ORMs, DB drivers, or adapter packages.
- **Pure domain:** Keep transport/serialization/ORM tags and driver error types out of domain entities.
- **Port ownership:** Keep interfaces in the core/consumer package; map DTOs and persistence rows explicitly at adapter edges.
- **Single composition root:** Wire concrete adapters only at the entry point (`cmd/*/main.go` or a shared `internal/app` DI constructor reused by E2E suites).

## 4. Mandatory E2E Test Policy
Create a new E2E integration test whenever a change requires end-to-end validation. Load the matching E2E skill under `.agents/skills/` (such as `go-rest-e2e-testing` for Go REST APIs or `playwright-e2e-typescript` for web/UI flows) before scaffolding or adding specs.

- **Changes that REQUIRE a new E2E test:**
  - New or modified HTTP/REST endpoints, routes, request/response contracts, or status codes
  - Authentication, authorization, or HTTP middleware chain changes
  - Cross-layer user workflows spanning transport -> core service -> real persistence/migrations or message brokers
  - Composition-root (`cmd/*` / `internal/app`) wiring, config binding, or outbound third-party boundary integrations
- **Changes that DO NOT require a new E2E test (keep in unit/adapter layers):**
  - Pure domain logic edge cases and combinatorial input validation already covered by fast unit tests
  - Internal refactors that do not alter external contracts, wiring, or persistence schemas (existing E2E suite must still pass)
  - Documentation, comments, or build/lint housekeeping
- **E2E authoring rules:**
  - Test against the real wired HTTP stack and ephemeral infrastructure (e.g., `testcontainers-go`), faking only external third-party network boundaries.
  - Isolate test data (unique IDs/tenants per test) so parallel runs remain deterministic.
  - If Docker or required E2E runtime dependencies are unavailable in the current environment, still author the E2E test, verify compilation/types, and explicitly report in handoff that live execution could not be run.

## 5. Verification Before Done (Tiered)
Run the repo's checks and report actual outputs (never claim unrun checks passed):
- [ ] **Inner loop:** Core unit tests + boundary/import check pass (fast, deterministic; no live DB/network required for core)
- [ ] **Adapter/contract gate (when touched):** Integration/contract tests pass
- [ ] **Outer E2E gate (mandatory when Section 4 triggers or when requested):** New E2E test is added and passing alongside affected feature/smoke specs (e.g., `go test -race -tags=e2e ./tests/e2e/...`); do not self-heal or alter *existing* E2E assertions/selectors without approval
- [ ] Linter and typecheck pass
- [ ] `git status` and `git diff --stat` show only intended files

## 6. Escalation & Handoff (Yield to Navigator)
- Pause and ask the navigator before crossing an unapproved layer boundary, changing public contracts/schemas, modifying *existing* test files, or resolving ambiguous requirements.
- End every response with: (a) what changed (including whether Section 4 triggered a new E2E test and why), (b) commands run + results, (c) remaining risks or unverified assumptions, and (d) the next proposed slice for navigator approval.
