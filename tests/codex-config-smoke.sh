#!/usr/bin/env bash
set -euo pipefail

if [[ -n "${CODEX_HOME:-}" ]]; then
  codex_home=$CODEX_HOME
  mkdir -p "$codex_home"
else
  codex_home=$(mktemp -d "$HOME/.codex-smoke.XXXXXX")
  trap 'rm -rf "$codex_home"' EXIT
fi
export CODEX_HOME=$codex_home

mkdir -p "$CODEX_HOME/skills/workspace-user-smoke"
printf '%s\n' 'user skill stays' > "$CODEX_HOME/skills/workspace-user-smoke/USER.md"
printf '%s\n' '---' 'name: workspace-user-smoke' 'description: User override smoke fixture.' '---' '' 'User skill stays.' \
  > "$CODEX_HOME/skills/workspace-user-smoke/SKILL.md"
test "$(cat "$CODEX_HOME/skills/workspace-user-smoke/USER.md")" = 'user skill stays'
grep -Fq 'description: User override smoke fixture.' "$CODEX_HOME/skills/workspace-user-smoke/SKILL.md"

python3 /tmp/codex-app-server-smoke.py "$CODEX_HOME"
printf '%s\n' \
  '[mcp_servers.gitnexus]' \
  'command = "/bin/echo"' \
  'args = ["user-config"]' > "$CODEX_HOME/config.toml"
codex mcp list | grep -q '/bin/echo.*user-config'
test "$(cat "$CODEX_HOME/skills/workspace-user-smoke/USER.md")" = 'user skill stays'
grep -Fq 'description: User override smoke fixture.' "$CODEX_HOME/skills/workspace-user-smoke/SKILL.md"

echo 'Codex app-server skills and MCP calls passed; user config and skill remain intact'
