#!/usr/bin/env bash
set -euo pipefail

repo="https://github.com/tsongpon/tool-kit.git"
tmp_dir=$(mktemp -d)
trap 'rm -rf "$tmp_dir"' EXIT

git clone --depth 1 --quiet "$repo" "$tmp_dir"

agents_file=$(find "$tmp_dir" -maxdepth 3 -iname "AGENTS.md" | head -n 1 || true)
if [[ -z "$agents_file" ]]; then
  echo "Error: AGENTS.md not found. Files in repo:"
  find "$tmp_dir" -maxdepth 2 -not -path '*/.git*'
  exit 1
fi
cp "$agents_file" ./AGENTS.md

skills_dir=$(find "$tmp_dir" -maxdepth 3 -type d -name "skills" | head -n 1 || true)
if [[ -z "$skills_dir" ]]; then
  echo "Error: skills directory not found. Files in repo:"
  find "$tmp_dir" -maxdepth 2 -not -path '*/.git*'
  exit 1
fi
mkdir -p ./.agents
cp -R "$skills_dir" ./.agents/
# Record what tool-kit installed so go-update-agents.sh can tell its skills from the project's.
find "$skills_dir" -mindepth 1 -maxdepth 1 -type d -exec basename {} \; | sort >./.agents/.toolkit-skills
git -C "$tmp_dir" rev-parse --short HEAD >./.agents/.toolkit-version

project_file_created=false
if [[ ! -e ./AGENTS.project.md ]]; then
  cat >./AGENTS.project.md <<'EOT'
# AGENTS.project.md

Project-specific commands and conventions, read alongside `AGENTS.md`.
`go-init-agents.sh` never overwrites this file. Replace each TODO, or write
"none" if it does not apply.

## Commands
- Run locally: TODO
- Unit tests: TODO
- Integration/contract tests: TODO
- E2E tests: TODO
- Lint: TODO
- Typecheck/build: TODO

## Conventions
- TODO
EOT
  project_file_created=true
fi

echo "Imported:"
echo "  - ${agents_file#"$tmp_dir"/} -> ./AGENTS.md"
echo "  - ${skills_dir#"$tmp_dir"/} -> ./.agents/skills"
if [[ "$project_file_created" == true ]]; then
  echo "Created ./AGENTS.project.md: fill in the TODOs with this project's commands."
else
  echo "Kept existing ./AGENTS.project.md"
fi
