#!/usr/bin/env bash
# Set up AGENTS.md and the tool-kit skills for one or more stacks in a project.
#
#   bash init-agents.sh --stack <stack>[,<stack>...]
#
# Stacks are the directories under agant/stacks/ (e.g., go, svelte). Use a
# comma-separated list for a repository with several, e.g. --stack go,svelte.
set -euo pipefail

repo="https://github.com/tsongpon/tool-kit.git"

usage() { sed -n '2,7p' "$0" | sed 's/^# \{0,1\}//'; }

stacks=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --stack)
      [[ $# -ge 2 ]] || { echo "Error: --stack needs a value." >&2; exit 2; }
      stacks="$2"
      shift 2
      ;;
    --stack=*)
      stacks="${1#--stack=}"
      shift
      ;;
    -h | --help)
      usage
      exit 0
      ;;
    *)
      echo "Unknown option: $1" >&2
      usage >&2
      exit 2
      ;;
  esac
done

tmp_dir=$(mktemp -d)
trap 'rm -rf "$tmp_dir"' EXIT

git clone --depth 1 --quiet "$repo" "$tmp_dir"

agents_file="$tmp_dir/agant/agents/AGENTS.md"
skills_dir="$tmp_dir/agant/skills"
stacks_dir="$tmp_dir/agant/stacks"
for path in "$agents_file" "$skills_dir" "$stacks_dir"; do
  if [[ ! -e "$path" ]]; then
    echo "Error: ${path#"$tmp_dir"/} not found in $repo" >&2
    exit 1
  fi
done

available=$(find "$stacks_dir" -mindepth 1 -maxdepth 1 -type d -exec basename {} \; | sort | paste -sd ' ' -)
if [[ -z "$stacks" ]]; then
  echo "Error: --stack is required. Available stacks: $available" >&2
  exit 2
fi
IFS=',' read -r -a stack_list <<<"$stacks"
for st in "${stack_list[@]}"; do
  if [[ ! -f "$stacks_dir/$st/skills.txt" ]]; then
    echo "Error: unknown stack '$st'. Available stacks: $available" >&2
    exit 2
  fi
done

skills=$(for st in "${stack_list[@]}"; do sed '/^[[:space:]]*$/d' "$stacks_dir/$st/skills.txt"; done | sort -u)
for s in $skills; do
  if [[ ! -d "$skills_dir/$s" ]]; then
    echo "Error: skill '$s' is listed for a stack but missing from agant/skills/" >&2
    exit 1
  fi
done

cp "$agents_file" ./AGENTS.md
mkdir -p ./.agents/skills
for s in $skills; do
  rm -rf "./.agents/skills/$s"
  cp -R "$skills_dir/$s" "./.agents/skills/$s"
done
# Record what tool-kit installed so update-agents.sh can tell its skills from the project's.
printf '%s\n' "$skills" >./.agents/.toolkit-skills
printf '%s\n' "${stack_list[@]}" | paste -sd ',' - >./.agents/.toolkit-stack
git -C "$tmp_dir" rev-parse --short HEAD >./.agents/.toolkit-version

project_file_created=false
if [[ ! -e ./AGENTS.project.md ]]; then
  {
    cat <<'EOT'
# AGENTS.project.md

Project-specific commands and conventions, read alongside `AGENTS.md`.
`init-agents.sh` never overwrites this file. Replace each TODO, or write
"none" if it does not apply.
EOT
    for st in "${stack_list[@]}"; do
      template="$stacks_dir/$st/AGENTS.project.md"
      [[ -f "$template" ]] || continue
      echo
      if [[ ${#stack_list[@]} -gt 1 ]]; then
        # Several stacks: nest each template under its own heading.
        echo "## $st"
        echo
        sed 's/^## /### /' "$template"
      else
        cat "$template"
      fi
    done
  } >./AGENTS.project.md
  project_file_created=true
fi

echo "Imported (stack: $(paste -sd ',' ./.agents/.toolkit-stack)):"
echo "  - AGENTS.md -> ./AGENTS.md"
for s in $skills; do
  echo "  - skill $s -> ./.agents/skills/$s"
done
if [[ "$project_file_created" == true ]]; then
  echo "Created ./AGENTS.project.md: fill in the TODOs with this project's commands."
else
  echo "Kept existing ./AGENTS.project.md"
fi
