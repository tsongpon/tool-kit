# tool-kit

Reusable engineering rules and skills for AI coding agents, packaged so they can
be imported into any project.

## Contents

```text
agant/
  agents/
    AGENTS.md      # standing engineering rules for AI agents
  skills/
    hexagonal-architecture/SKILL.md
    go-rest-e2e-testing/SKILL.md
scripts/
  go-init-agents.sh  # copies AGENTS.md + skills into a project
```

### AGENTS.md

Operating model (**Human Navigator, Agent Driver**), test fencing and
Red-Green-Refactor guardrails, simple-design (YAGNI) rules, hexagonal
architecture boundaries, the mandatory E2E test policy, verification gates, and
handoff expectations.

### Skills

| Skill | Use when |
| --- | --- |
| `hexagonal-architecture` | scaffolding, refactoring, or auditing services built with ports & adapters |
| `go-rest-e2e-testing` | writing Go REST E2E tests with real wiring, migrations, and `testcontainers-go` |

## Usage in a project

Source the helper and point it at this repository, then run it from the target
project root:

```sh
# edit the `repo` variable in scripts/go-init-agents.sh to your fork URL first
source /path/to/tool-kit/scripts/go-init-agents.sh
```

The script clones the repository shallowly and copies `AGENTS.md` (root) plus
the skills directory into `.agents/skills/` of the current project.

> The script currently expects `AGENTS.md` and `.agents/skills/` at the
> repository root, while this repo keeps them under `agant/`. Adjust the source
> paths in the script (or restructure the repo) before relying on it.
