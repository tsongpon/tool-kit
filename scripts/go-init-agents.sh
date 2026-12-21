go-init-agents() {
  local repo="https://github.com/<your-username>/<your-agents-repo>.git"
  local tmp_dir
  tmp_dir=$(mktemp -d)

  git clone --depth 1 --quiet "$repo" "$tmp_dir"
  cp "$tmp_dir/AGENTS.md" ./AGENTS.md
  mkdir -p ./.agents
  cp -R "$tmp_dir/.agents/skills" ./.agents/

  rm -rf "$tmp_dir"
  echo "Imported AGENTS.md and skills."
}
