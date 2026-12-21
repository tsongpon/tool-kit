---
name: hexagonal-architecture
description: Design, implement, refactor, and review backend services using Hexagonal Architecture (Ports and Adapters). Use when the user asks to scaffold a service, write features, refactor legacy code, or audit repositories for hexagonal architecture, ports and adapters, clean domain boundaries, or decoupled Go and backend services.
---
# Hexagonal Architecture

Guide the design, implementation, refactoring, and review of software services using the Hexagonal Architecture (Ports and Adapters) pattern so business logic stays isolated from external frameworks, transport layers, and databases without drowning in redundant interfaces.

## When to Use

- Scaffolding a new backend service, module, or feature using hexagonal architecture or ports and adapters
- Adding new endpoints, message consumers, CLI commands, or database integrations to a hexagonal codebase
- Refactoring tightly coupled or layered code to decouple domain rules from HTTP, gRPC, or ORM dependencies
- Auditing or reviewing a codebase to check whether package boundaries and dependency directions follow the pattern

## Core Rules and Reasoning

1. **Point all dependencies inward toward the application core.**
   The core owns business rules and must outlive frameworks and databases. Core packages (`domain`, `ports`, `services` or `usecases`) only import:
   - other core packages;
   - the standard library, except transport and persistence packages (`net/http`, `database/sql`);
   - small, pure, in-process libraries the project explicitly allows (for example `github.com/google/uuid`, `golang.org/x/crypto/bcrypt`, a JWT library).

   They never import web routers, ORMs, database drivers, or adapter packages.

2. **Keep domain models pure.**
   Avoid putting transport or persistence metadata (such as ORM annotations, SQL column tags, or HTTP validation tags) on domain entities. Coupling domain structs to external serialization formats forces core changes whenever a database column or API payload changes.

3. **Define interfaces only at real I/O or adapter boundaries (avoid interface pollution).**
   Do not create 1:1 interfaces for every internal struct, helper, or domain entity. Extract an interface only when crossing an external I/O or process boundary, when 2+ production implementations exist, or when handler unit tests need to isolate a driving adapter from the use-case layer:
   - **Driven (Output) Ports (Required):** Technology-agnostic interfaces owned by the core (defined in `core/ports` or directly inside the consuming `core/services` package) for external I/O capabilities such as storage, payment gateways, caches, or event publishers. Required even when there is only one production implementation.
   - **Driving (Input) Ports (Pragmatic / Optional):** Use concrete application service structs (`*OrderService`) by default in Go and languages with implicit interfaces unless multiple driving adapters share a strict contract or handler unit tests specifically require mocking the use-case layer (in which case a small consumer-side interface inside the driving adapter package is also idiomatic).
   - **Domain & Adapters (Concrete):** Keep domain entities, value objects, pure domain calculators, and adapter constructors (`NewPostgresRepo` returning `*PostgresRepo`) concrete rather than wrapping them in redundant interfaces.
   - **Not ports:** in-process password hashing, JWT/token signing, UUID generation, serialization, validation helpers, retry math. Keep them concrete in the core. If signing or hashing calls a remote service (KMS, HSM, Vault), it is I/O and needs a driven port.
   - **Time and randomness:** in-process but nondeterministic. Pass the value in (`now`, a generated ID) or inject a function such as `func() time.Time`; introduce an interface only if a function is not enough.
   - **Test doubles do not justify an interface for in-process code.** If the only alternative to an in-process type is a stub you wrote, keep it concrete until a second production implementation lands. This does not apply to driven I/O ports or to the handler-test interface described above.

4. **Translate data at the adapter boundary.**
   - **Driving Adapters** (HTTP handlers, gRPC servers, CLI commands, queue consumers) parse external requests into DTOs, validate transport concerns, map inputs to domain types, invoke the application service or driving port, and translate domain errors into transport status codes.
   - **Driven Adapters** (SQL repositories, REST clients, cache stores, in-memory fakes) implement driven ports, mapping domain entities to persistence rows or external API payloads and translating driver errors (such as `sql.ErrNoRows`) into domain-level errors.

5. **Wire concrete dependencies in a single composition root.**
   Instantiate driven adapters, inject them into core services, and pass core services into driving adapters in one place: an importable wiring package (`internal/app` in Go) that both `cmd/api/main.go` and the E2E suite call, so tests exercise production wiring. Keep `main.go` thin: load config, call `internal/app`, run the server. Wiring directly in `main.go` is fine for a service whose tests do not need to import it. Core constructors accept driven port interfaces rather than instantiating concrete adapters themselves.

## Workflow Steps

### 1. Structure Directories Clearly

When starting a new project (default Go layout shown; adapt naming conventions to match an existing repository or target language):

```text
service-name/
├── cmd/
│   └── api/
│       └── main.go                 # Thin entry point: config, call internal/app, run
└── internal/
    ├── app/                        # Composition root: wires adapters and core
    ├── core/
    │   ├── domain/                 # Pure concrete entities, value objects, domain errors
    │   ├── ports/                  # Boundary interfaces (or define driven ports in services/)
    │   └── services/               # Concrete use-case orchestration consuming driven ports
    └── adapters/
        ├── handler/                # Driving adapters (HTTP, gRPC, CLI, consumers)
        └── repository/             # Driven adapters (Postgres, Redis, in-memory, APIs)
```

If working inside an existing codebase, inspect its layout first and preserve its naming conventions (in Go, defining driven interfaces directly inside the consuming `services` package and omitting a separate `ports/` package when driving ports are concrete is idiomatic and encouraged).

### 2. Implement Inside-Out

Work in small vertical slices: one behavior at a time, not a whole layer across every feature. Start each slice with a failing test for the requested behavior, then follow this order within the slice to prevent infrastructure details from leaking inward. Skip steps the slice does not touch, and add tests at each layer as you reach it.

1. **Domain:** Model concrete entities, value objects, invariants, and sentinel domain errors (such as `ErrNotFound` or `ErrInvalidInput`). Write constructors or methods that enforce business invariants without creating interfaces for pure domain types.
2. **Ports:** Declare minimal, narrow interfaces strictly for external driven I/O dependencies (and driving ports only when justified by multiple entry points or handler-isolation tests). Pass `context.Context` (in Go) and domain types rather than driver transactions or HTTP requests.
3. **Services (Use Cases):** Implement the business workflow as a concrete service struct operating on domain models and driven port interfaces.
4. **Driven Adapters:** Implement persistence or third-party integrations as concrete types with dedicated row/payload structs and explicit mapping functions (`toDomain`, `fromDomain`).
5. **Driving Adapters:** Implement transport handlers with dedicated request/response DTOs and explicit error-to-status mapping.
6. **Composition Root:** Wire concrete implementations together in `internal/app` and start the server or runner from `main`.

For Go, read [references/go-slice.md](references/go-slice.md) when scaffolding a service or writing a first slice. It shows every step above in one compilable example.

### 3. Verify Architectural Boundaries

Before completing code generation, refactoring, or an architecture review, verify every item below:

- **Import check:** Confirm zero files inside `core/` import adapter packages, web frameworks (`net/http`, `gin`, `echo`, `express`, `fastapi`), or database drivers (`gorm`, `pgx`, `sqlx`, `database/sql`, `prisma`, `sqlalchemy`). In Go, run this from the module root when shell access is available, adapting the paths and package list to the repository; it exits non-zero on a violation:

  ```sh
  bash <<'CHECK'
  out=$(go list -f '{{$p := .ImportPath}}{{range .Imports}}{{$p}} -> {{.}}{{"\n"}}{{end}}' ./internal/core/...) || exit 1
  if grep -E -- '-> (net/http|database/sql|.*/internal/(adapters|app)|gorm\.io|github\.com/(jackc/pgx|jmoiron/sqlx|gin-gonic|labstack/echo))(/|$)' <<<"$out"; then
    echo "Boundary violation: core imports the packages above" >&2
    exit 1
  fi
  CHECK
  ```

  The check covers direct, non-test imports only. Review any other non-core import by hand against Rule 1. For lasting enforcement, suggest a `depguard` rule in the project's `golangci-lint` config.
- **Interface hygiene check:** Confirm every interface crosses an I/O or adapter boundary (including handler-test isolation) or represents genuine polymorphism (2+ production implementations). Remove speculative 1:1 interfaces on domain models, internal helpers, or concrete adapter constructors.
- **Tag and annotation check:** Confirm domain types contain no database, ORM, or HTTP binding tags/decorators unless the user explicitly opts into pragmatic tag sharing.
- **Error boundary check:** Confirm driven adapters translate infrastructure errors into domain errors before returning, and driving adapters map domain errors to transport responses without leaking raw stack traces or SQL errors.
- **Testability check:** Confirm core services can be unit-tested using lightweight in-memory or fake driven adapters without starting a database or network server.

### 4. Conduct Architecture Reviews (When Auditing Existing Repos)

When asked to evaluate whether a repository follows hexagonal architecture, inspect and report on:

1. **Dependency Direction:** Identify any inward-to-outward import violations.
2. **Domain Purity:** Flag framework types, serialization tags, or ORM models inside the core.
3. **Port Ownership & Interface Hygiene:** Check that interfaces live with the core/consumer rather than inside concrete adapter packages, and flag unnecessary interface pollution on internal structs or pure domain types.
4. **Adapter Translation:** Check whether raw framework contexts or driver errors cross port boundaries.
5. **Composition Root:** Verify concrete wiring happens only in the composition root (`internal/app` or `cmd/*`).

Provide concrete refactoring steps with file paths for any boundary leaks or redundant abstractions found.

## Gotchas

- **Interface pollution ("Java-style" 1:1 interfaces):** Wrapping pure domain objects, internal calculators, or concrete adapters in interfaces adds indirection without decoupling I/O. Keep pure logic concrete and reserve interfaces for real external boundaries.
- **Anemic pass-through services:** Do not turn every simple CRUD table into five layers of ceremony unless requested. Put genuine validation and business invariants in `domain` so the separation earns its complexity.
- **Leaking database transactions into ports:** Avoid passing `*sql.Tx` or ORM session objects into port methods. When atomic multi-repository updates are needed, define a technology-agnostic `Transactor` or unit-of-work port in the core and implement transaction propagation in the persistence adapter (for example, via `context.Context` in Go). For a Go implementation, read [references/go-transactor.md](references/go-transactor.md).
- **Defining interfaces in the producer package:** In Go and TypeScript, placing `UserRepository` inside `adapters/postgres` forces `core/services` to import `postgres`, inverting the dependency direction. Keep port interfaces in `core/ports` or inside the consuming `core/services` package.
