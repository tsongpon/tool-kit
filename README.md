# tool-kit

Reusable engineering rules and skills for AI coding agents, packaged so they can
be imported into any project.

## Contents

```text
agant/
  agents/
    AGENTS.md      # standing engineering rules for AI agents
  skills/
    application-logging/
      SKILL.md
      references/  # Java/Spring and Go setup, loaded only when needed
      evals/       # test prompts for checking the skill
    hexagonal-architecture/
      SKILL.md
      references/  # Go examples, loaded only when needed
    go-rest-e2e-testing/SKILL.md
  stacks/
    go/            # skills.txt (skills to install) + AGENTS.project.md template
    svelte/
scripts/
  init-agents.sh    # copies AGENTS.md + a stack's skills into a project
  update-agents.sh  # updates a project that is already set up
```

### AGENTS.md

One set of rules for both backend and front-end projects: operating model
(**Human Navigator, Agent Driver**), test fencing and Red-Green-Refactor
guardrails, simple-design (YAGNI) rules, hexagonal architecture boundaries
(backends), the mandatory E2E test policy (API and UI triggers), verification
gates, handoff expectations, safety rules, logging, and front-end rules.

Stack-specific detail lives elsewhere: how-to guides in skills, and each
project's commands and conventions in `AGENTS.project.md`.

### Stacks

| Stack | Skills installed | `AGENTS.project.md` template covers |
| --- | --- | --- |
| `go` | `application-logging`, `hexagonal-architecture`, `go-rest-e2e-testing` | Go test, lint, build, and E2E commands |
| `svelte` | `application-logging` (for server-side code) | Vitest, Playwright, `svelte-check`, Svelte version, design system |

To add a stack, create `agant/stacks/<name>/skills.txt` (one skill per line) and
an `AGENTS.project.md` template starting at `## Commands`.

### Skills

| Skill | Use when |
| --- | --- |
| `hexagonal-architecture` | scaffolding, refactoring, or auditing services built with ports & adapters |
| `go-rest-e2e-testing` | writing Go REST E2E tests with real wiring, migrations, and `testcontainers-go` |
| `application-logging` | writing or reviewing code that logs, handles errors, calls other services, or consumes messages (Java/Spring, Go) |

## Usage in a project

Run the script from the target project root and choose the stack:

```sh
cd /path/to/your-project
bash /path/to/tool-kit/scripts/init-agents.sh --stack go
bash /path/to/tool-kit/scripts/init-agents.sh --stack svelte
bash /path/to/tool-kit/scripts/init-agents.sh --stack go,svelte  # repo with both
```

Run it with `bash`; do not `source` it. It sets strict shell options and calls
`exit` on errors, which would affect your current shell.

The script shallow-clones the repository, then copies `AGENTS.md` to the project
root and the stack's skills into `.agents/skills/`. It overwrites an existing
`AGENTS.md` and any skills with the same names, so commit local changes first.

If `AGENTS.project.md` does not exist, the script creates a starter version from
the stack's template (one section per stack when several are given). Put the
project's own commands and conventions there; later runs leave it alone.

It copies what is pushed to the default branch, not your local checkout. To
import from a fork, edit the `repo` variable in the script.

## Updating a project

To pull the latest `AGENTS.md` and skills into a project that is already set
up, run from the project root:

```sh
bash /path/to/tool-kit/scripts/update-agents.sh --dry-run  # show what would change
bash /path/to/tool-kit/scripts/update-agents.sh
bash /path/to/tool-kit/scripts/update-agents.sh --stack go,svelte  # change stacks
```

It replaces `AGENTS.md`, updates each skill for the project's stacks, adds new
skills, and removes skills that tool-kit installed but the stacks no longer use. It does not touch `AGENTS.project.md`
or skills the project added itself under `.agents/skills/`.

Tool-kit skills are replaced whole, so local edits to them are lost; put
project-specific guidance in `AGENTS.project.md` or a separately named skill.
The script refuses to run if `AGENTS.md` or `.agents/` has uncommitted changes;
`--force` overrides that.

Which skills came from tool-kit is recorded in `.agents/.toolkit-skills`, the
stacks in `.agents/.toolkit-stack`, and the imported commit in
`.agents/.toolkit-version`; commit all three. Projects set up before these
files existed get them on the first update, which cannot yet detect skills
removed from tool-kit. Projects without `.toolkit-stack` are treated as `go`,
which matches the skills the old script installed.

The scripts were previously named `go-init-agents.sh` and
`go-update-agents.sh`; update any docs or aliases that call the old names.
