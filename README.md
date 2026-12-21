# tool-kit

Reusable engineering rules and skills for AI coding agents, packaged so they can
be imported into any project.

## Contents

```text
agant/
  agents/
    AGENTS.md      # standing engineering rules for AI agents
  skills/
    hexagonal-architecture/
      SKILL.md
      references/  # Go examples, loaded only when needed
    go-rest-e2e-testing/SKILL.md
scripts/
  go-init-agents.sh  # copies AGENTS.md + skills into a project
```

### AGENTS.md

Operating model (**Human Navigator, Agent Driver**), test fencing and
Red-Green-Refactor guardrails, simple-design (YAGNI) rules, hexagonal
architecture boundaries, the mandatory E2E test policy, verification gates,
handoff expectations, and safety rules.

### Skills

| Skill | Use when |
| --- | --- |
| `hexagonal-architecture` | scaffolding, refactoring, or auditing services built with ports & adapters |
| `go-rest-e2e-testing` | writing Go REST E2E tests with real wiring, migrations, and `testcontainers-go` |

## Usage in a project

Run the script from the target project root:

```sh
cd /path/to/your-project
bash /path/to/tool-kit/scripts/go-init-agents.sh
```

Run it with `bash`; do not `source` it. It sets strict shell options and calls
`exit` on errors, which would affect your current shell.

The script shallow-clones the repository, then copies `AGENTS.md` to the project
root and the skills into `.agents/skills/`. It overwrites an existing `AGENTS.md`
and any skill files with the same names, so commit local changes first.

If `AGENTS.project.md` does not exist, the script creates a starter version. Put
the project's own commands and conventions there; later runs leave it alone.

It copies what is pushed to the default branch, not your local checkout. To
import from a fork, edit the `repo` variable in the script.
