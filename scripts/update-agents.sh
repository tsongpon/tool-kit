#!/usr/bin/env bash
# Update AGENTS.md and the tool-kit skills in a project set up by init-agents.sh.
#
#   bash update-agents.sh [--dry-run] [--force] [--stack <stack>[,<stack>...]]
#
# - Replaces AGENTS.md with the latest version.
# - Replaces each skill for the project's stacks and adds new ones.
# - Removes skills that tool-kit installed but the stacks no longer use.
# - Never touches AGENTS.project.md or skills the project added itself.
# - Stacks come from .agents/.toolkit-stack; --stack changes them.
set -euo pipefail

repo="https://github.com/tsongpon/tool-kit.git"
manifest=".agents/.toolkit-skills" # skills installed by tool-kit, one per line
version_file=".agents/.toolkit-version"
stack_file=".agents/.toolkit-stack"     # stacks chosen at setup, comma-separated

dry_run=false
force=false
stacks=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --dry-run) dry_run=true; shift ;;
    --force) force=true; shift ;;
    --stack)
      [[ $# -ge 2 ]] || { echo "Error: --stack needs a value." >&2; exit 2; }
      stacks="$2"
      shift 2
      ;;
    --stack=*) stacks="${1#--stack=}"; shift ;;
    -h | --help)
      sed -n '2,10p' "$0" | sed 's/^# \{0,1\}//'
      exit 0
      ;;
    *)
      echo "Unknown option: $1 (use --dry-run, --force or --stack)" >&2
      exit 2
      ;;
  esac
done

if [[ ! -f ./AGENTS.md || ! -d ./.agents/skills ]]; then
  echo "Error: ./AGENTS.md or ./.agents/skills not found." >&2
  echo "Run this from the project root, or set the project up with init-agents.sh first." >&2
  exit 1
fi

# Everything below is replaced, so refuse to run over uncommitted edits.
if [[ "$force" == false ]] && git rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  dirty=$(git status --porcelain -- AGENTS.md .agents 2>/dev/null || true)
  if [[ -n "$dirty" ]]; then
    echo "Error: uncommitted changes in files this script replaces:" >&2
    echo "$dirty" >&2
    echo "Commit or stash them, or rerun with --force." >&2
    exit 1
  fi
fi

tmp_dir=$(mktemp -d)
trap 'rm -rf "$tmp_dir"' EXIT

git clone --depth 1 --quiet "$repo" "$tmp_dir"
new_version=$(git -C "$tmp_dir" rev-parse --short HEAD)
old_version=$(cat "$version_file" 2>/dev/null || echo "unknown")

agents_file="$tmp_dir/agant/agents/AGENTS.md"
skills_dir="$tmp_dir/agant/skills"
stacks_dir="$tmp_dir/agant/stacks"
for path in "$agents_file" "$skills_dir" "$stacks_dir"; do
  if [[ ! -e "$path" ]]; then
    echo "Error: ${path#"$tmp_dir"/} not found in $repo" >&2
    exit 1
  fi
done

# Projects set up before stacks existed got every skill, which was the Go set.
stack_note=""
if [[ -z "$stacks" ]]; then
  if [[ -f "$stack_file" ]]; then
    stacks=$(tr -d '[:space:]' <"$stack_file")
  else
    stacks="go"
    stack_note=" (no $stack_file found; assuming go, use --stack to change)"
  fi
fi
available=$(find "$stacks_dir" -mindepth 1 -maxdepth 1 -type d -exec basename {} \; | sort | paste -sd ' ' -)
IFS=',' read -r -a stack_list <<<"$stacks"
for st in "${stack_list[@]}"; do
  if [[ ! -f "$stacks_dir/$st/skills.txt" ]]; then
    echo "Error: unknown stack '$st'. Available stacks: $available" >&2
    exit 2
  fi
done
stacks=$(printf '%s\n' "${stack_list[@]}" | paste -sd ',' -)

upstream_skills=$(for st in "${stack_list[@]}"; do sed '/^[[:space:]]*$/d' "$stacks_dir/$st/skills.txt"; done | sort -u)
for s in $upstream_skills; do
  if [[ ! -d "$skills_dir/$s" ]]; then
    echo "Error: skill '$s' is listed for a stack but missing from agant/skills/" >&2
    exit 1
  fi
done

# Without a manifest (projects set up before this script existed), treat every
# local skill that also exists upstream as tool-kit's. Removed skills cannot be
# detected on this first run.
if [[ -f "$manifest" ]]; then
  managed=$(sort "$manifest")
else
  managed=""
  for s in $upstream_skills; do
    [[ -d ".agents/skills/$s" ]] && managed=$(printf '%s\n%s' "$managed" "$s")
  done
  managed=$(printf '%s\n' "$managed" | sed '/^$/d' | sort)
fi

run() {
  if [[ "$dry_run" == true ]]; then
    echo "    would run: $*"
  else
    "$@"
  fi
}

echo "tool-kit $old_version -> $new_version, stack: $stacks$stack_note"
[[ "$dry_run" == true ]] && echo "(dry run: nothing will be changed)"

changes=0

if cmp -s "$agents_file" ./AGENTS.md; then
  echo "  unchanged  AGENTS.md"
else
  echo "  updated    AGENTS.md"
  run cp "$agents_file" ./AGENTS.md
  changes=$((changes + 1))
fi

for s in $upstream_skills; do
  src="$skills_dir/$s"
  dst=".agents/skills/$s"
  if [[ ! -d "$dst" ]]; then
    echo "  added      skill $s"
    run cp -R "$src" "$dst"
    changes=$((changes + 1))
  elif diff -rq "$src" "$dst" >/dev/null 2>&1; then
    echo "  unchanged  skill $s"
  elif ! printf '%s\n' "$managed" | grep -qx "$s"; then
    # A local skill with the same name that tool-kit did not install.
    echo "  skipped    skill $s (exists locally and was not installed by tool-kit)"
  else
    echo "  updated    skill $s"
    # Replace the whole directory so files deleted upstream are removed too.
    run rm -rf "$dst"
    run cp -R "$src" "$dst"
    changes=$((changes + 1))
  fi
done

for s in $managed; do
  if ! printf '%s\n' "$upstream_skills" | grep -qx "$s" && [[ -d ".agents/skills/$s" ]]; then
    echo "  removed    skill $s (no longer used by stack $stacks)"
    run rm -rf ".agents/skills/$s"
    changes=$((changes + 1))
  fi
done

if [[ "$dry_run" == false ]]; then
  printf '%s\n' "$upstream_skills" >"$manifest"
  echo "$new_version" >"$version_file"
  echo "$stacks" >"$stack_file"
fi

if [[ ! -e ./AGENTS.project.md ]]; then
  echo "Note: ./AGENTS.project.md is missing. Run init-agents.sh once to create a starter version."
fi

if [[ "$changes" -eq 0 ]]; then
  echo "Already up to date."
elif [[ "$dry_run" == false ]]; then
  echo "$changes change(s) applied. Review with: git diff --stat -- AGENTS.md .agents"
fi
