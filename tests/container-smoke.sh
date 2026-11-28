#!/usr/bin/env bash
set -euo pipefail
image=${1:?usage: tests/container-smoke.sh <image>}
script_dir=$(cd "$(dirname "$0")" && pwd)
name="multica-smoke-$$"
hermes_volume="multica-hermes-smoke-$$"
codex_volume="multica-codex-smoke-$$"
cleanup() {
  docker rm -f "$name" >/dev/null 2>&1 || true
  docker volume rm "$hermes_volume" "$codex_volume" >/dev/null 2>&1 || true
}
trap cleanup EXIT

identity=$(docker run --rm --entrypoint sh "$image" -lc 'id -u; id -g; whoami; echo "$HOME"; pwd')
expected=$(printf '1000\n1000\nmultica\n/home/multica\n/home/multica/multica_workspaces')
[[ "$identity" == "$expected" ]]

docker run --rm --network none --entrypoint sh "$image" -lc '
  set -e
  doctor=$(gitnexus doctor 2>&1)
  printf "%s\n" "$doctor" | grep -Fq "Full-text search: available"
  printf "%s\n" "$doctor" | grep -Fq "VECTOR extension: available"
  printf "%s\n" "$doctor" | grep -Fq "analyze=load-only"
  printf "%s\n" "$doctor" | grep -E "Full-text search: available|VECTOR extension: available|analyze=load-only"
'

docker run --rm --entrypoint sh "$image" -lc '
  set -e
  pi --version
  codex --version
  multica version
  hermes --version
  hermes acp --check
  gh --version
  docker --version
  chromium --version
  chrome-devtools-mcp --version
  python3 --version
  jq --version
  node --version
  node --version | grep -q "^v26\."
  npm --version
  pnpm --version
  command -v host
  command -v dig
  command -v nslookup
  command -v ping
  command -v wget
  command -v ip
  command -v ss
  command -v nc
  command -v traceroute
  test "$(id -u)" = 1000
  test "$(sudo -n id -u)" = 0
  for dir in /etc/codex /etc/codex/hooks /etc/codex/hooks/guard-vnext; do
    test -x "$dir"
    test "$(stat -c "%a:%u:%g" "$dir")" = 755:0:0
  done
  test -r /etc/codex/config.toml
  test -r /etc/codex/hooks/guard-vnext/observe_stop.py
  test -r /etc/codex/hooks/guard-vnext/guard_vnext.py
  test -r "$HOME/.agents/skills/gitnexus-cli/SKILL.md"
  test "$(find "$HOME/.agents/skills" -mindepth 2 -maxdepth 2 -name SKILL.md | wc -l)" -eq 12
  test "$(stat -c "%u:%g" "$HOME/.agents/skills/gitnexus-cli/SKILL.md")" = 1000:1000
  doctor=$(gitnexus doctor 2>&1)
  printf "%s\n" "$doctor" | grep -Fq "Full-text search: available"
  printf "%s\n" "$doctor" | grep -Fq "VECTOR extension: available"
  printf "%s\n" "$doctor" | grep -Fq "analyze=load-only"
  printf "%s\n" "$doctor" | grep -E "Full-text search: available|VECTOR extension: available|analyze=load-only"
  python3 -c '\''import pathlib,tomllib; c=tomllib.loads(pathlib.Path("/etc/codex/config.toml").read_text()); assert c["hooks"]["Stop"][0]["hooks"][0]["timeout"] == 8; assert c["mcp_servers"]["gitnexus"]["args"] == ["mcp"]'\''
'

docker volume create "$codex_volume" >/dev/null
docker run --rm -e CODEX_HOME=/home/multica/.codex \
  -v "$codex_volume:/home/multica/.codex" \
  -v "$script_dir/codex-config-smoke.sh:/tmp/codex-config-smoke.sh:ro" \
  -v "$script_dir/codex-app-server-smoke.py:/tmp/codex-app-server-smoke.py:ro" \
  --entrypoint bash "$image" /tmp/codex-config-smoke.sh
docker run --rm -e CODEX_HOME=/home/multica/.codex \
  -v "$codex_volume:/home/multica/.codex" \
  -v "$script_dir/codex-config-smoke.sh:/tmp/codex-config-smoke.sh:ro" \
  -v "$script_dir/codex-app-server-smoke.py:/tmp/codex-app-server-smoke.py:ro" \
  --entrypoint bash "$image" /tmp/codex-config-smoke.sh

docker run --rm --network none -e PYTHONPATH=/opt/hermes \
  -v "$script_dir/gitnexus-mcp-smoke.py:/tmp/gitnexus-mcp-smoke.py:ro" \
  --entrypoint /opt/hermes/.venv/bin/python "$image" /tmp/gitnexus-mcp-smoke.py

docker run --rm -i --env PYTHONPATH=/opt/hermes --entrypoint /opt/hermes/.venv/bin/python "$image" - \
  < "$script_dir/hermes-mcp-smoke.py"

docker volume create "$hermes_volume" >/dev/null
docker run --rm -v "$hermes_volume:/home/multica/.hermes" --entrypoint sh "$image" -c '
  set -e
  test "$(id -u):$(id -g)" = 1000:1000
  printf "persisted\n" > "$HOME/.hermes/smoke-marker"
  test "$(stat -c "%u:%g" "$HOME/.hermes")" = 1000:1000
'
docker run --rm -v "$hermes_volume:/home/multica/.hermes" --entrypoint sh "$image" -c '
  set -e
  test "$(cat "$HOME/.hermes/smoke-marker")" = persisted
  test "$(stat -c "%u:%g" "$HOME/.hermes/smoke-marker")" = 1000:1000
'

docker run -d --name "$name" "$image" >/dev/null
for _ in $(seq 1 60); do
  [[ "$(docker inspect -f '{{.State.Status}}' "$name")" == running ]] || break
  status=$(docker exec "$name" cat /run/multica-workspace/status 2>/dev/null || true)
  health=$(docker inspect -f '{{.State.Health.Status}}' "$name" 2>/dev/null || true)
  if [[ "$status" == auth-missing && "$health" == unhealthy ]]; then break; fi
  sleep 2
done
[[ "$(docker inspect -f '{{.State.Status}}' "$name")" == running ]]
[[ "$(docker exec "$name" cat /run/multica-workspace/status)" == auth-missing ]]
[[ "$(docker inspect -f '{{.State.Health.Status}}' "$name")" == unhealthy ]]
docker stop --time 10 "$name" >/dev/null
[[ "$(docker inspect -f '{{.State.Status}}' "$name")" == exited ]]
[[ "$(docker inspect -f '{{.State.ExitCode}}' "$name")" == 0 ]]
echo 'container smoke tests passed: identity, tools, GitNexus doctor/MCP, system config, skills, Stop Guard, network diagnostics, sudo, missing-auth health, stop'
