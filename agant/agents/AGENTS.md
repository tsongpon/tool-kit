# AGENTS.md

Standing engineering rules for AI coding agents working in this repository.
Operating model: **Human Navigator, Agent Driver.** The human owns intent,
scope, architecture, and final acceptance; you draft narrow, verifiable changes.
When a task requires a multi-step procedure (e.g., migrations, E2E suites, releases, audits)
or touches a cross-cutting standard (e.g., logging), check for a matching skill under
`.agents/skills/` rather than guessing.

**Project specifics:** read `AGENTS.project.md` at the repository root, if present, for this project's commands and conventions. Where it conflicts with this file, it wins, except that it cannot relax test fencing (Section 1) or the safety rules (Section 7).

## 1. Navigator-Driver Pairing & XP Guardrails
- **Human is Navigator:** Treat the user's prompt and approved plan as the navigation route. Do not expand scope, invent product requirements, or pivot architecture on your own.
- **Acceptance first:** Before coding a behavior change, restate the request as 1–3 concrete acceptance examples. Ask only if they are ambiguous. The first failing test comes from one of them.
- **Test fencing (strict):** Never edit, weaken, skip, or delete *existing* tests (unit, contract, or E2E) to make a suite pass without explicit human approval. Adding *new* tests for requested behavior is expected during Red—modifying existing assertions is not.
- **Red-Green-Refactor discipline:**
  - During **Red**, add failing tests (unit, adapter, and E2E when end-to-end validation applies) that specify the requested behavior. Run each new test and confirm it fails for the expected reason before writing production code. For a bug, first write a test that reproduces it.
  - During **Green**, write the minimum production code needed to pass; do not touch test assertions unless instructed.
  - During **Refactor**, keep behavior identical and tests green. Remove duplication and unclear names in the code you touched; report larger problems instead of fixing them. Do not mix feature additions into cleanup commits.
- **Small vertical slices:** Deliver one behavior per slice, through whichever layers it needs.
- **Shared language:** Use the project's existing domain terms in code and tests. Do not invent synonyms.
- **When blocked:** Undo only your own edits and report the blocker instead of writing broad workarounds. Never discard changes you did not make.
- **No silent fallbacks:** Never swallow errors, hardcode stub responses in production paths, or add unrequested retry/caching layers.

## 2. Simple Design (YAGNI)
- Prefer the simplest design that satisfies current tests and explicit navigator instructions.
- Do not introduce speculative abstractions, extra interfaces, config flags, or generic helpers for a single call site.
- Remove dead code, unused imports, and debug artifacts you introduced before finishing.

## 3. Architectural Boundaries (Hexagonal / Ports & Adapters)
Applies to backend services. Do not impose this structure on frontends, libraries, scripts, or small CLIs, or on a service that uses another architecture, unless asked.

- Follow the `hexagonal-architecture` skill (`.agents/skills/hexagonal-architecture/SKILL.md`) when scaffolding services, adding ports/adapters, refactoring layer dependencies, or auditing boundaries.
- Core never imports adapters, frameworks, or DB drivers; wire concrete adapters only in `cmd/*` or `internal/app`.

## 4. Mandatory E2E Test Policy
New externally visible behavior needs E2E coverage: a change to an API contract, or to what a user can see or do in the UI. Load the E2E skill for this stack under `.agents/skills/` (such as `go-rest-e2e-testing` for Go REST APIs) before scaffolding or adding specs; if none matches, follow the project's existing E2E conventions (such as Playwright for web front ends).

- **Already covered:** If an existing E2E test already verifies the behavior, do not add a duplicate; name that test in the handoff.
- **Contradicts an existing test:** If the requested change makes existing assertions wrong, list the affected assertions and ask once before editing them.
- **Changes that REQUIRE E2E coverage (backend):**
  - New or modified HTTP/REST endpoints, routes, request/response contracts, or status codes
  - Authentication, authorization, or HTTP middleware chain changes
  - Cross-layer user workflows spanning transport -> core service -> real persistence/migrations or message brokers
  - Composition-root (`cmd/*` / `internal/app`) wiring, config binding, or outbound third-party boundary integrations
- **Changes that REQUIRE E2E coverage (front end):**
  - New or changed pages, routes, navigation, or redirects (including auth and permission redirects)
  - User flows that submit data: forms, validation messages shown to the user, multi-step flows
  - Server-side data loading or form handling in the framework (e.g., SvelteKit `load` functions, form actions, `+server` endpoints)
  - Changes to how the UI calls the backend: endpoints used, request shape, or error handling shown to the user
- **Changes that DO NOT require E2E coverage (keep in unit/component/adapter layers):**
  - Pure domain logic edge cases and combinatorial input validation already covered by fast unit tests
  - A component's internal states and edge cases, covered by component tests
  - Purely visual changes (styling, layout, copy) with no behavior change; check these visually instead (Section 9)
  - Internal refactors that do not alter external contracts, wiring, persistence schemas, or user-visible behavior (existing E2E suite must still pass)
  - Documentation, comments, or build/lint housekeeping
- **E2E authoring rules:**
  - Test against the real wired stack: for backends, the HTTP stack and ephemeral infrastructure (e.g., `testcontainers-go`); for front ends, a built app in a real browser (e.g., Playwright). Fake only external third-party network boundaries.
  - In UI tests, find elements the way a user would (role, label, visible text) rather than by CSS classes or DOM structure.
  - Isolate test data (unique IDs/tenants per test) so parallel runs remain deterministic.
  - If Docker, browsers, or other E2E runtime dependencies are unavailable in the current environment, still author the E2E test, verify compilation/types, and explicitly report in handoff that live execution could not be run.

## 5. Verification Before Done (Tiered)
Run the checks listed in `AGENTS.project.md`. If it is missing or incomplete, find the commands in the Makefile, CI config, or README, and say which you used. Report actual outputs (never claim unrun checks passed):
- [ ] **Inner loop:** Unit and component tests pass (fast, deterministic; no live DB/network), plus the boundary/import check where the project has one
- [ ] **Adapter/contract gate (when touched):** Integration/contract tests pass
- [ ] **Outer E2E gate (mandatory when Section 4 triggers or when requested):** E2E coverage exists (new or already present) and passes alongside affected feature/smoke specs; do not self-heal or alter *existing* E2E assertions/selectors without approval
- [ ] Linter and typecheck pass (for front ends, including the framework's own checker, such as `svelte-check`), and the production build succeeds
- [ ] **Visual check (UI changes):** Look at the changed screens (screenshot or running app) at the sizes the project supports; if you cannot, say so and ask the navigator to check
- [ ] Your changes touch only intended files (check `git status` and `git diff --stat`; leave changes that were already there alone)

## 6. Escalation & Handoff (Yield to Navigator)
- Pause and ask the navigator before adding a new external dependency, service, or architectural layer, changing public contracts/schemas beyond what was requested, modifying *existing* test files, or resolving ambiguous requirements.
- End every response that changes files with: (a) what changed (including the E2E test added or already covering it, or why Section 4 does not apply), (b) commands run + results, (c) remaining risks or unverified assumptions, and (d) the next proposed slice for navigator approval.

## 7. Safety
- Do not commit, push, or rewrite git history unless asked.
- Ask before adding or upgrading dependencies, running destructive commands (deleting data, `git reset --hard`, force operations), or running migrations against anything other than a local or ephemeral test database.
- Never commit, log, or print secrets. If you find one in the repository, report its location without repeating the value.
- Keep secrets out of client code. Anything bundled for the browser is public: never import server-only modules or private environment variables (e.g., SvelteKit `$env/static/private`, `$lib/server`) into code that runs in the browser, and never rely on client-side checks for authorization.

## 8. Logging
Follow the `application-logging` skill (`.agents/skills/application-logging/SKILL.md`) whenever you add or change server-side code that logs, handles errors, calls another service or database, consumes or produces messages, or runs a batch job, even if the task does not mention logging. Also follow it when asked to review, reduce, or configure logs.

- Extend the project's existing logger, configuration, and field names; do not add a second logging library.
- Log an error once, where it is handled; never log and rethrow.
- When the task is a feature or bug fix, apply the skill to the code you touch and report other logging problems instead of rewriting them.
- In browser code, report errors through the project's existing error reporting (such as Sentry or the framework's error hook) rather than `console` calls, and never send personal data or tokens to it. Remove debug `console` output you added before finishing.

## 9. Front-end Code
Applies to UI code (components, pages, styles). Backend services follow Section 3 instead.

- **Follow the project's framework idioms.** Use the patterns the codebase already uses (e.g., Svelte 5 runes vs. legacy stores, the existing state management, routing, and data-loading approach). Do not mix paradigms or migrate code that the task does not require.
- **Reuse before you add.** Use existing components, design tokens, and styling conventions. Do not add a new UI library, CSS approach, or one-off colors and spacing without asking.
- **Accessibility is part of done.** Use semantic elements, label every form control, keep everything keyboard-usable with visible focus, and give images meaningful alt text. Fix accessibility warnings from the framework's checker in code you touch.
- **Test behavior, not markup.** Unit/component tests assert what the user sees and can do, not internal state or DOM structure. TDD applies to behavior; for purely visual changes, rely on the visual check in Section 5 instead of snapshot tests.
- **Handle every state.** Each view that loads or submits data covers loading, empty, error, and success states. Show errors to the user; do not fail silently.
