#!/usr/bin/env bash
# Tests for plugins/thryx/scripts/connect.sh against stubs of `claude`,
# `codex`, `security`, and `osascript` that record every call. PATH holds only the
# stubs and the tools the script needs, so the real Keychain, dialogs, and
# Claude Code config are never touched.
set -uo pipefail

root=$(cd "$(dirname "$0")/.." && pwd)
script="$root/plugins/thryx/scripts/connect.sh"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

pass=0
fail=0
expect() {
  local desc=$1
  shift
  if "$@" >/dev/null 2>&1; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $desc"; fi
}

sys="$tmp/sys"
mkdir -p "$sys"
for b in bash sh env jq cat grep sed mv head paste python3 dirname; do
  p=$(command -v "$b") && ln -sf "$p" "$sys/$b"
done

stubs="$tmp/stubs"
mkdir -p "$stubs"
# Both client stubs list each server at the URL the old script gave it:
# thryx-<workspace> at the per-workspace endpoint, except the names in
# $FOREIGN, which point elsewhere (a server someone added by hand).
stub_url='stub_url() { case " ${FOREIGN:-} " in *" $1 "*) echo "https://staging.example/mcp" ;; *) case $1 in thryx-*) echo "https://app.thryx.io/api/v1/mcp/${1#thryx-}" ;; *) echo "https://example.test/$1" ;; esac ;; esac; }'
# claude mcp get|remove <name>; claude mcp add-json --scope user <name> <json>;
# claude mcp list prints one "<name>: <url> (HTTP) - status" line per server.
cat >"$stubs/claude" <<'STUB'
#!/usr/bin/env bash
eval "$STUB_URL"
printf '%s\n' "claude $*" >>"$STUB_DIR/calls"
case "$1 $2" in
  "mcp get") grep -qxF "$3" "$STUB_DIR/servers" ;;
  "mcp list") [ -z "${LIST_FAIL:-}" ] || exit 1; while IFS= read -r s; do printf '%s: %s (HTTP) - ✔ Connected\n' "$s" "$(stub_url "$s")"; done <"$STUB_DIR/servers" ;;
  "mcp remove") [ "$3" != "${REMOVE_FAIL:-}" ] || exit 1; grep -vxF "$3" "$STUB_DIR/servers" >"$STUB_DIR/s.tmp"; mv "$STUB_DIR/s.tmp" "$STUB_DIR/servers" ;;
  "mcp add-json") [ -z "${ADD_JSON_FAIL:-}" ] || exit 1; printf '%s\n' "$6" >"$STUB_DIR/json"; printf '%s\n' "$5" >>"$STUB_DIR/servers" ;;
  "mcp add") [ -z "${ADD_FAIL:-}" ] || exit 1; printf '%s\n' "$7" >>"$STUB_DIR/servers" ;;
esac
STUB
# Codex writes a canonical TOML entry, as mcp add does in the real CLI.
cat >"$stubs/codex" <<'STUB'
#!/usr/bin/env bash
eval "$STUB_URL"
printf '%s\n' "codex $*" >>"$STUB_DIR/calls"
case "$1 $2" in
  "mcp get") grep -qxF "$3" "$STUB_DIR/servers" ;;
  "mcp list") while IFS= read -r s; do jq -nc --arg n "$s" --arg u "$(stub_url "$s")" '{name: $n, enabled: true, transport: {type: "streamable_http", url: $u}}'; done <"$STUB_DIR/servers" | jq -s -c . ;;
  "mcp remove") grep -vxF "$3" "$STUB_DIR/servers" >"$STUB_DIR/s.tmp"; mv "$STUB_DIR/s.tmp" "$STUB_DIR/servers" ;;
  "mcp add")
    [ -z "${CODEX_ADD_FAIL:-}" ] || exit 1
    printf '%s\n' "$*" >"$STUB_DIR/codex-config"
    grep -qxF "$3" "$STUB_DIR/servers" 2>/dev/null || printf '%s\n' "$3" >>"$STUB_DIR/servers"
    python3 - "$3" "$5" "${7:-}" <<'PYCONFIG'
import os, pathlib, re, sys
home = pathlib.Path(os.environ.get("CODEX_HOME", str(pathlib.Path.home() / ".codex")))
home.mkdir(parents=True, exist_ok=True)
p = home / "config.toml"
s = p.read_text() if p.exists() else ""
s = re.sub(r"(?ms)^\[mcp_servers\." + re.escape(sys.argv[1]) + r"\]\n.*?(?=^\[|\Z)", "", s)
entry = "\n\n[mcp_servers." + sys.argv[1] + ']\nurl = "' + sys.argv[2] + '"\n'
if sys.argv[3]:
    entry += 'bearer_token_env_var = "' + sys.argv[3] + '"\n'
p.write_text(s.rstrip() + entry)
PYCONFIG
    ;;

esac
STUB
# security find-generic-password -s S -a A [-w]; add-generic-password -U -s S -a A -l L -w T
cat >"$stubs/security" <<'STUB'
#!/usr/bin/env bash
cmd=$1; shift
s=""; a=""; w=""; wflag=false
while [ $# -gt 0 ]; do
  case $1 in
    -s) s=$2; shift 2 ;;
    -a) a=$2; shift 2 ;;
    -l) shift 2 ;;
    -w) wflag=true; if [ $# -ge 2 ]; then w=$2; shift 2; else shift; fi ;;
    *) shift ;;
  esac
done
printf '%s\n' "security $cmd -s $s -a $a" >>"$STUB_DIR/calls"
case $cmd in
  find-generic-password) v=$(grep -F "$s/$a=" "$STUB_DIR/kc" 2>/dev/null | head -1) || exit 44; [ -n "$v" ] || exit 44; $wflag && printf '%s\n' "${v#*=}"; exit 0 ;;
  add-generic-password) { grep -vF "$s/$a=" "$STUB_DIR/kc" 2>/dev/null; printf '%s\n' "$s/$a=$w"; } >"$STUB_DIR/kc.tmp"; mv "$STUB_DIR/kc.tmp" "$STUB_DIR/kc" ;;
esac
STUB
# osascript: prints $DIALOG_ANSWER, or exits 1 (Cancel) when it is empty.
cat >"$stubs/osascript" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "osascript dialog" >>"$STUB_DIR/calls"
[ -n "${DIALOG_ANSWER:-}" ] || exit 1
printf '%s\n' "$DIALOG_ANSWER"
STUB
chmod +x "$stubs"/*
envmode="$tmp/envmode"
mkdir -p "$envmode"
ln -sf "$stubs/claude" "$envmode/claude"
ln -sf "$stubs/codex" "$envmode/codex"

# run <mode: keychain|env> <VAR=value ...> -- <args...>: sets $out and $code.
# SEED_SERVERS and SEED_KC preload the stubs' state.
run() {
  local mode=$1
  shift
  rm -rf "$tmp/stub"
  mkdir -p "$tmp/stub/codex-home"
  printf '%s' "${SEED_CONFIG:-}" >"$tmp/stub/codex-home/config.toml"
  : >"$tmp/stub/calls"
  printf '%s' "${SEED_SERVERS:-}" >"$tmp/stub/servers"
  printf '%s' "${SEED_KC:-}" >"$tmp/stub/kc"
  rm -rf "$tmp/.grok"
  if [ -n "${SEED_GROK:-}" ]; then
    mkdir -p "$tmp/.grok"
    printf '%s' "$SEED_GROK" >"$tmp/.grok/config.toml"
  fi
  if [ -n "${SEED_GROK_HELPER:-}" ]; then
    mkdir -p "$tmp/.grok"
    printf '%s\n' '#!/bin/sh' 'echo token' >"$tmp/.grok/thryx-mcp-headers"
  fi
  local envs=()
  while [ "$1" != -- ]; do envs+=("$1"); shift; done
  shift
  local path="$stubs:$sys"
  [ "$mode" = env ] && path="$envmode:$sys"
  out=$(env -i HOME="$tmp" PATH="$path" STUB_DIR="$tmp/stub" STUB_URL="$stub_url" CODEX_HOME="$tmp/stub/codex-home" "${envs[@]+"${envs[@]}"}" bash "$script" "$@" 2>&1)
  code=$?
}
called() { grep -q "$1" "$tmp/stub/calls"; }
export tmp stubs sys
helper_out() { # run the stored helper with the stubs and print the header
  env -i PATH="$stubs:$sys" STUB_DIR="$tmp/stub" "$@" sh -c "$(jq -r .headersHelper "$tmp/stub/json")" | jq -r .Authorization
}
export -f helper_out

# --- OAuth is the default, including where a Keychain and a token variable exist ---
run keychain DIALOG_ANSWER=tok-shared THRYX_TOKEN=secret-abc --
expect "oauth: exit 0" [ "$code" -eq 0 ]
expect "oauth: adds one user-scope HTTP server, no headers" called "claude mcp add --scope user --transport http thryx https://app.thryx.io/api/v1/mcp?tools=all"
expect "oauth: does not touch the Keychain, a dialog, or a token helper" bash -c '! grep -qE "^(security|osascript) |add-json" "$1/stub/calls"' _ "$tmp"
expect "oauth: token never in calls or output" bash -c '! grep -q secret-abc "$1/stub/calls" && ! grep -q tok-shared <<<"$2"' _ "$tmp" "$out"
expect "oauth: says to authenticate" grep -qF "choose Authenticate" <<<"$out"
expect "oauth: says which list the connection gets" grep -qF "every ThryX tool (?tools=all)" <<<"$out"

run keychain -- --set-token
expect "set-token: rejected before any calls" bash -c '[ "$2" -eq 2 ] && [ ! -s "$1/stub/calls" ]' _ "$tmp" "$code"
expect "set-token: says sign-in is OAuth" grep -qF "sign-in is OAuth" <<<"$out"

# --- personal token remains an explicit fallback ---
run env -- --token-var THRYX_TOKEN
expect "token-var: unset token exits 1" [ "$code" -eq 1 ]
expect "token-var: says how to set it" grep -qF "export THRYX_TOKEN='<your token>'" <<<"$out"
expect "token-var: says where to mint a token" grep -qF "Account settings -> Your agent -> + New token" <<<"$out"
expect "token-var: unset token adds nothing" bash -c '! grep -q add-json "$1/stub/calls"' _ "$tmp"

run env THRYX_TOKEN=secret-abc -- --token-var THRYX_TOKEN
expect "token-var: exit 0" [ "$code" -eq 0 ]
expect "token-var: helper reads THRYX_TOKEN" bash -c '[ "$(helper_out THRYX_TOKEN=t-1)" = "Bearer t-1" ]'
expect "token-var: token never in config or output" bash -c '! grep -q secret-abc "$1/stub/json" && ! grep -q secret-abc <<<"$2"' _ "$tmp" "$out"
expect "token-var: says the token goes in a bearer header" grep -qF "sends the token as a bearer header" <<<"$out"

run keychain THRYX_TOKEN_KLEVER=k -- --token-var THRYX_TOKEN_KLEVER
expect "token-var: named variable even where the Keychain exists" bash -c '! grep -q "^security\|osascript" "$1/stub/calls"' _ "$tmp"
expect "token-var: helper reads that variable" bash -c '[ "$(helper_out THRYX_TOKEN_KLEVER=k2)" = "Bearer k2" ]'

# --- existing servers and bad input ---
SEED_SERVERS=$'thryx\n' run env --
expect "existing: exit 0 and not replaced" bash -c '[ "$2" -eq 0 ] && ! grep -q "mcp add\|mcp remove" "$1/stub/calls"' _ "$tmp" "$code"
expect "existing: suggests --replace for a bearer entry" grep -qF -- "--replace" <<<"$out"

SEED_SERVERS=$'thryx\n' run env -- --replace
expect "replace: removes, then adds without a header" bash -c '[ "$(grep -oE "mcp (remove thryx|add --scope user --transport http thryx)" "$1/stub/calls" | paste -sd, -)" = "mcp remove thryx,mcp add --scope user --transport http thryx" ]' _ "$tmp"

run env -- ogxo
expect "workspace argument: exit 2, nothing called" bash -c '[ "$2" -eq 2 ] && [ ! -s "$1/stub/calls" ]' _ "$tmp" "$code"
expect "workspace argument: says one server reaches every workspace" grep -qF "takes no workspace" <<<"$out"
run env -- --own-token
expect "own-token: removed, exit 2" bash -c '[ "$2" -eq 2 ] && [ ! -s "$1/stub/calls" ]' _ "$tmp" "$code"
run env -- --token-var 'x;y'
expect "bad variable name: exit 2" [ "$code" -eq 2 ]

# --- old per-workspace entries ---
SEED_SERVERS=$'thryx-ogxo\nthryx-klever\nother\n' run env --
expect "old entries: exit 0 and listed" bash -c '[ "$2" -eq 0 ] && grep -qF "Found 2 per-workspace entries (thryx-ogxo, thryx-klever)" <<<"$3"' _ "$tmp" "$code" "$out"
expect "old entries: none removed without --clean-old" bash -c '! grep -q "mcp remove" "$1/stub/calls" && grep -qx thryx-ogxo "$1/stub/servers" && grep -qx thryx-klever "$1/stub/servers"' _ "$tmp"
SEED_SERVERS=$'thryx-ogxo\nthryx-klever\nthryx-staging\nother\n' run env FOREIGN=thryx-staging -- --clean-old
expect "clean-old: removes only per-workspace ThryX entries at user scope, after adding thryx" bash -c '[ "$2" -eq 0 ] && [ "$(grep -oE "mcp (add --scope user --transport http thryx|remove [^ ]+ --scope user)" "$1/stub/calls" | paste -sd, -)" = "mcp add --scope user --transport http thryx,mcp remove thryx-ogxo --scope user,mcp remove thryx-klever --scope user" ] && [ "$(paste -sd, - <"$1/stub/servers")" = "thryx-staging,other,thryx" ]' _ "$tmp" "$code"
SEED_SERVERS=$'thryx-ogxo\n' run env ADD_FAIL=1 -- --clean-old
expect "clean-old: a failed add removes nothing" bash -c '[ "$2" -eq 1 ] && ! grep -q "mcp remove" "$1/stub/calls" && grep -qx thryx-ogxo "$1/stub/servers"' _ "$tmp" "$code"
SEED_SERVERS=$'thryx-ogxo\n' run env CODEX_ADD_FAIL=1 -- --client codex --clean-old
expect "codex clean-old: a failed add removes nothing" bash -c '[ "$2" -eq 1 ] && ! grep -q "mcp remove" "$1/stub/calls" && grep -qx thryx-ogxo "$1/stub/servers"' _ "$tmp" "$code"
SEED_SERVERS=$'thryx\nthryx-ogxo\n' run env -- --clean-old
expect "clean-old: works when thryx already exists, never removes thryx" bash -c '[ "$2" -eq 0 ] && [ "$(grep -oE "mcp remove [^ ]+" "$1/stub/calls" | paste -sd, -)" = "mcp remove thryx-ogxo" ]' _ "$tmp" "$code"
SEED_SERVERS=$'thryx-ogxo\n' run env REMOVE_FAIL=thryx-ogxo -- --clean-old
expect "clean-old: a failed removal exits 1 and says how" bash -c '[ "$2" -eq 1 ] && grep -qF "Could not remove thryx-ogxo" <<<"$3"' _ "$tmp" "$code" "$out"
SEED_SERVERS=$'thryx-ogxo\n' run env LIST_FAIL=1 -- --clean-old
expect "clean-old: unreadable list removes nothing" bash -c '[ "$2" -eq 0 ] && ! grep -q "mcp remove" "$1/stub/calls" && grep -qF "claude mcp list" <<<"$3"' _ "$tmp" "$code" "$out"
SEED_SERVERS=$'thryx-ogxo\nthryx-local\nthryx\n' run env FOREIGN=thryx-local -- --client codex --clean-old
expect "codex clean-old: removes the old entry, keeps thryx and a foreign thryx-*" bash -c '[ "$2" -eq 0 ] && [ "$(grep -oE "codex mcp remove [^ ]+" "$1/stub/calls" | paste -sd, -)" = "codex mcp remove thryx-ogxo" ] && grep -qx thryx "$1/stub/servers" && grep -qx thryx-local "$1/stub/servers"' _ "$tmp" "$code"
SEED_SERVERS=$'thryx-ogxo\n' run env -- --client codex
expect "codex old entries: listed, not removed" bash -c '[ "$2" -eq 0 ] && grep -qF "Found 1 per-workspace entries (thryx-ogxo)" <<<"$3" && ! grep -q "mcp remove" "$1/stub/calls"' _ "$tmp" "$code" "$out"

# --- Codex OAuth, with the personal token as an explicit option ---
run keychain DIALOG_ANSWER=tok-codex THRYX_TOKEN=secret-abc -- --client codex
expect "codex oauth: exit 0" [ "$code" -eq 0 ]
expect "codex oauth: adds the URL with no bearer variable" grep -qxF 'mcp add thryx --url https://app.thryx.io/api/v1/mcp' "$tmp/stub/codex-config"
expect "codex oauth: config has no bearer or helper" python3 -c 'import pathlib,sys,tomllib; s=tomllib.loads(pathlib.Path(sys.argv[1]).read_text())["mcp_servers"]["thryx"]; assert s["url"]=="https://app.thryx.io/api/v1/mcp"; assert "bearer_token_env_var" not in s and "http_headers_helper" not in s' "$tmp/stub/codex-home/config.toml"
expect "codex oauth: no token in output" bash -c '! grep -q secret-abc <<<"$1" && ! grep -q tok-codex <<<"$1"' _ "$out"
expect "codex oauth: says the list is the core" grep -qF "discover_tools" <<<"$out"
SEED_SERVERS=$'thryx\n' run keychain -- --client codex
expect "codex oauth: preserves an existing entry" bash -c '[ "$2" -eq 0 ] && ! grep -qE "mcp add|security|osascript" "$1/stub/calls"' _ "$tmp" "$code"
run keychain -- --client codex --set-token
expect "codex oauth: rejects --set-token before any calls" bash -c '[ "$2" -eq 2 ] && [ ! -s "$1/stub/calls" ]' _ "$tmp" "$code"
SEED_CONFIG=$'model = "test-model"\n\n[mcp_servers.other]\nurl = "https://example.com/mcp"\n\n[mcp_servers.thryx]\nurl = "https://old.example/mcp"\nbearer_token_env_var = "OLD_TOKEN"\n' SEED_SERVERS=$'thryx\n' run keychain -- --client codex --replace
expect "codex oauth: replace drops the bearer variable" python3 -c 'import pathlib,sys,tomllib; c=tomllib.loads(pathlib.Path(sys.argv[1]).read_text()); s=c["mcp_servers"]["thryx"]; assert s["url"]=="https://app.thryx.io/api/v1/mcp" and "bearer_token_env_var" not in s; assert c["model"]=="test-model"; assert c["mcp_servers"]["other"]["url"]=="https://example.com/mcp"' "$tmp/stub/codex-home/config.toml"
SEED_CONFIG=$'model = "unchanged"\n' run keychain CODEX_ADD_FAIL=1 -- --client codex
expect "codex oauth: registration failure preserves config" bash -c '[ "$2" -eq 1 ] && [ "$(cat "$1/stub/codex-home/config.toml")" = "$3" ]' _ "$tmp" "$code" 'model = "unchanged"'
run keychain THRYX_TOKEN_KLEVER=secret-codex -- --client codex --token-var THRYX_TOKEN_KLEVER
expect "codex token-var: bearer variable, no Keychain" bash -c 'grep -qF -- "--bearer-token-env-var THRYX_TOKEN_KLEVER" "$1/stub/codex-config" && ! grep -qE "^(security|osascript) " "$1/stub/calls" && ! grep -q secret-codex <<<"$2"' _ "$tmp" "$out"

# --- Grok OAuth ---
run env -- --client grok
expect "grok oauth: exit 0" [ "$code" -eq 0 ]
expect "grok oauth: url only, no header" python3 -c 'import pathlib,sys,tomllib; c=tomllib.loads(pathlib.Path(sys.argv[1]).read_text()); s=c["mcp_servers"]["thryx"]; assert s=={"url":"https://app.thryx.io/api/v1/mcp","enabled":True}' "$tmp/.grok/config.toml"
SEED_GROK=$'disabled_mcp_servers = ["codex"]\n\n[mcp_servers.playwright]\ncommand = "npx"\n\n[mcp_servers.thryx-devx]\nurl = "https://app.thryx.io/api/v1/mcp/devx"\nenabled = true\n\n[mcp_servers.thryx-devx.headers]\nAuthorization = "Bearer secret-devx"\n\n[mcp_servers.thryx]\nurl = "https://app.thryx.io/api/v1/mcp"\nenabled = true\nheaders_helper = "'"$tmp"'/.grok/thryx-mcp-headers"\n' run env -- --client grok
expect "grok oauth: a helper is left until --replace" bash -c '[ "$2" -eq 0 ] && grep -q headers_helper "$1/.grok/config.toml" && grep -q secret-devx "$1/.grok/config.toml" && grep -qF -- "--replace" <<<"$3"' _ "$tmp" "$code" "$out"
SEED_GROK=$'disabled_mcp_servers = ["codex"]\n\n[mcp_servers.playwright]\ncommand = "npx"\n\n[mcp_servers.thryx-devx]\nurl = "https://app.thryx.io/api/v1/mcp/devx"\nenabled = true\n\n[mcp_servers.thryx-devx.headers]\nAuthorization = "Bearer secret-devx"\n\n[mcp_servers.thryx]\nurl = "https://app.thryx.io/api/v1/mcp"\nenabled = true\nheaders_helper = "'"$tmp"'/.grok/thryx-mcp-headers"\n' SEED_GROK_HELPER=1 run env -- --client grok --replace --clean-old
expect "grok oauth: replace and clean-old" python3 -c 'import pathlib,sys,tomllib; c=tomllib.loads(pathlib.Path(sys.argv[1]).read_text()); assert c["disabled_mcp_servers"]==["codex"]; assert set(c["mcp_servers"])=={"playwright","thryx"}; assert "headers_helper" not in c["mcp_servers"]["thryx"]; assert "secret-devx" not in pathlib.Path(sys.argv[1]).read_text()' "$tmp/.grok/config.toml"
expect "grok oauth: helper file removed and secret not printed" bash -c '[ ! -e "$1/.grok/thryx-mcp-headers" ] && ! grep -q secret-devx <<<"$2"' _ "$tmp" "$out"
run env -- --client grok --token-var THRYX_TOKEN
expect "grok oauth: rejects a token variable" [ "$code" -eq 2 ]
run keychain -- --client unknown
expect "unknown client: rejects before any calls" bash -c '[ "$2" -eq 2 ] && [ ! -s "$1/stub/calls" ]' _ "$tmp" "$code"

echo "thryx tests: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
