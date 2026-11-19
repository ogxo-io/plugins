#!/usr/bin/env bash
# Connect ThryX as one OAuth MCP server.
#   connect.sh [--client claude|codex|grok] [--token-var NAME] [--replace] [--clean-old]
# Adds an HTTP server named thryx for https://app.thryx.io/api/v1/mcp.
# No Authorization header is stored, so the client can sign in with OAuth.
# The person chooses workspaces on the consent screen. The agent names one
# on each call. Claude Code gets ?tools=all. Codex and Grok get the core list.
#
# --token-var NAME is the unattended personal-token fallback. The variable
# is named in the client config and never read here; that entry sends the
# token as a bearer header instead of signing in.
#
# --replace swaps an existing thryx entry (for example one that still sends
# a bearer token). Older per-workspace entries are named thryx-<workspace>
# and point at https://app.thryx.io/api/v1/mcp/<workspace>. --clean-old
# removes those after thryx is in place. thryx itself never matches.
set -uo pipefail

usage() { echo "usage: connect [--client claude|codex|grok] [--token-var NAME] [--replace] [--clean-old]" >&2; exit 2; }

client=claude
var=""
replace=false
clean_old=false
while [ $# -gt 0 ]; do
  case $1 in
    --client) [ $# -ge 2 ] || usage; client=$2; shift 2 ;;
    --token-var) [ $# -ge 2 ] || usage; var=$2; shift 2 ;;
    --replace) replace=true; shift ;;
    --clean-old) clean_old=true; shift ;;
    --set-token)
      echo "thryx: sign-in is OAuth. Revoke the app under Account settings -> Your agent -> Apps you allowed, then authenticate again from the client. For an unattended token, use --token-var NAME." >&2
      exit 2 ;;
    -*) usage ;;
    *) echo "thryx: connect takes no workspace; one server, thryx, reaches every workspace the sign-in allows" >&2; usage ;;
  esac
done
[ -z "$var" ] || [[ "$var" =~ ^[A-Za-z_][A-Za-z0-9_]*$ ]] || { echo "thryx: '$var' is not an environment variable name" >&2; exit 2; }

case $client in
  claude|codex|grok) ;;
  *) echo "thryx: --client must be claude, codex, or grok" >&2; exit 2 ;;
esac

name=thryx
if [ "$client" = claude ]; then
  url="https://app.thryx.io/api/v1/mcp?tools=all"
  lists="every ThryX tool (?tools=all)"
else
  url="https://app.thryx.io/api/v1/mcp"
  lists="a core of twenty tools; the agent finds the rest with discover_tools"
fi
grok_config="${HOME}/.grok/config.toml"
mint="For an unattended token, mint one under Account settings -> Your agent -> + New token, choosing 'Any workspace I belong to', and pass --token-var NAME. A token for one workspace reaches only that workspace."

old_re='^thryx-[A-Za-z0-9][A-Za-z0-9_-]*$'
old_url_re='^https://app\.thryx\.io/api/v1/mcp/[A-Za-z0-9_-]+$'
old_entries() {
  local list
  if [ "$client" = claude ]; then
    list=$(claude mcp list 2>/dev/null) || return 1
    printf '%s\n' "$list" | sed -nE 's#^(thryx-[A-Za-z0-9][A-Za-z0-9_-]*): https://app\.thryx\.io/api/v1/mcp/[A-Za-z0-9_-]+ .*#\1#p'
  elif [ "$client" = grok ]; then
    [ -f "$grok_config" ] || return 0
    python3 - "$grok_config" <<'PY' || return 1
import re, sys
from pathlib import Path
text = Path(sys.argv[1]).read_text()
name = None
url = None
names = []
header = re.compile(r"^\[mcp_servers\.(thryx-[A-Za-z0-9][A-Za-z0-9_-]*)\]\s*$")
url_re = re.compile(r'''^url\s*=\s*["'](https://app\.thryx\.io/api/v1/mcp/[A-Za-z0-9_-]+)["']\s*$''')
for line in text.splitlines():
    match = header.match(line)
    if match:
        if name and url:
            names.append(name)
        name = match.group(1)
        url = None
        continue
    if line.startswith("["):
        if name and url:
            names.append(name)
        name = None
        url = None
        continue
    found = url_re.match(line.strip())
    if name and found:
        url = found.group(1)
if name and url:
    names.append(name)
print("\n".join(names))
PY
  else
    command -v jq >/dev/null 2>&1 || return 1
    list=$(codex mcp list --json 2>/dev/null) || return 1
    printf '%s' "$list" | jq -r --arg re "$old_re" --arg url "$old_url_re" \
      '.[]? | select((.name // "" | test($re)) and (.transport.url // "" | test($url))) | .name'
  fi
}

finish() {
  local old n count failed=0
  if ! old=$(old_entries); then
    echo "Check '$client mcp list' for old thryx-<workspace> entries; the thryx entry replaces them."
    return 0
  fi
  [ -n "$old" ] || return 0
  count=$(printf '%s\n' "$old" | grep -c .)
  if ! $clean_old; then
    echo "Found $count per-workspace entries ($(printf '%s\n' "$old" | paste -sd, - | sed 's/,/, /g')). The thryx entry reaches the same workspaces only if the sign-in included them: after restarting, check with list_workspaces, then remove them with --clean-old."
    return 0
  fi
  while IFS= read -r n; do
    [[ "$n" =~ $old_re ]] || continue
    if [ "$client" = claude ]; then
      claude mcp remove "$n" --scope user >/dev/null 2>&1
    elif [ "$client" = grok ]; then
      python3 - "$grok_config" "$n" <<'PY'
import re, sys
from pathlib import Path
path, server = Path(sys.argv[1]), sys.argv[2]
text = path.read_text().splitlines(keepends=True)
drop = False
kept = []
for line in text:
    if re.match(r"^\[" + re.escape("mcp_servers." + server) + r"(\..*)?\]\s*$", line.strip()):
        drop = True
        continue
    if line.startswith("["):
        drop = False
    if not drop:
        kept.append(line)
path.write_text("".join(kept))
PY
    else
      codex mcp remove "$n" >/dev/null 2>&1
    fi
    if [ $? -eq 0 ]; then
      echo "Removed the old entry $n."
    else
      echo "Could not remove $n; remove it by hand." >&2
      failed=$((failed + 1))
    fi
  done < <(printf '%s\n' "$old")
  [ "$failed" -eq 0 ]
}

configure_grok() {
  command -v python3 >/dev/null 2>&1 || { echo "thryx: Python 3 is required to edit the Grok config" >&2; exit 1; }
  local status
  status=$(python3 - "$grok_config" "$url" "$replace" <<'PY'
import re, sys
from pathlib import Path
path, url, replace = Path(sys.argv[1]), sys.argv[2], sys.argv[3] == "true"
header = re.compile(r"^\[([^\]]+)\]\s*$")
def server_of(name):
    if not name or not name.startswith("mcp_servers."):
        return None
    return name[len("mcp_servers."):].split(".", 1)[0]
lines = path.read_text().splitlines() if path.exists() else []
sections = []
current = None
buf = []
for line in lines:
    match = header.match(line.strip())
    if match:
        if current is not None or buf:
            sections.append((current, buf))
        current = match.group(1)
        buf = [line]
    else:
        buf.append(line)
if current is not None or buf:
    sections.append((current, buf))
def body(buf):
    return "\n".join(buf)
thryx_body = ""
has_thryx = False
has_secret = False
for name, buf in sections:
    if server_of(name) != "thryx":
        continue
    has_thryx = True
    thryx_body += "\n" + body(buf)
    if name != "mcp_servers.thryx":
        has_secret = True
    if re.search(r"^(headers_helper|bearer_token_file|bearer_token_env_var)\s*=", body(buf), re.M):
        has_secret = True
    if re.search(r"^\s*Authorization\s*=", body(buf), re.M):
        has_secret = True
oauth = has_thryx and not has_secret and re.search(r'''^url\s*=\s*["']''' + re.escape(url) + r'''["']''', thryx_body, re.M)
if has_thryx and not replace:
    print("needs-replace" if has_secret or not oauth else "already-oauth")
    sys.exit(0)
kept = []
for name, buf in sections:
    if server_of(name) == "thryx":
        continue
    kept.extend(buf)
helper = re.search(r'''^headers_helper\s*=\s*["']([^"']+)["']''', thryx_body, re.M)
if helper and helper.group(1).endswith("/thryx-mcp-headers"):
    Path(helper.group(1)).expanduser().unlink(missing_ok=True)
text = "\n".join(kept).rstrip() + "\n\n"
block = '[mcp_servers.thryx]\nurl = "' + url + '"\nenabled = true\n'
path.parent.mkdir(parents=True, exist_ok=True)
path.write_text(text + block)
print("replaced" if has_thryx else "added")
PY
) || { echo "thryx: could not edit $grok_config" >&2; exit 1; }
  case $status in
    added|replaced)
      echo "Configured $name ($url) in Grok with OAuth. It lists $lists."
      echo "Start a new Grok session. Grok opens a browser to sign in when the server connects. On the consent screen, choose the workspaces this connection may reach."
      ;;
    already-oauth)
      echo "$name is already connected in Grok with OAuth. Start a new Grok session and sign in when the browser opens if it is not signed in yet."
      ;;
    needs-replace)
      echo "$name is already configured in Grok with a bearer token or header helper. The OAuth entry has no header; run this again with --replace."
      ;;
    *) echo "thryx: could not edit $grok_config" >&2; exit 1 ;;
  esac
}

if [ -n "$var" ]; then
  if [ "$client" = claude ]; then
    command -v claude >/dev/null 2>&1 || { echo "thryx: the claude command was not found" >&2; exit 1; }
    command -v jq >/dev/null 2>&1 || { echo "thryx: jq is required" >&2; exit 1; }
    if [ -z "${!var:-}" ]; then
      echo "\$$var is not set in the environment Claude Code started with."
      echo "$mint"
      echo "Then add this to your shell profile (for example ~/.zshrc) and restart Claude Code:"
      echo ""
      echo "  export $var='<your token>'"
      echo ""
      echo "Then run this again. Don't paste the token into the chat."
      exit 1
    fi
    if claude mcp get "$name" >/dev/null 2>&1 && ! $replace; then
      echo "$name is already connected. Run this again with --replace to switch its token variable."
      finish
      exit
    fi
    if claude mcp get "$name" >/dev/null 2>&1 && $replace; then
      claude mcp remove "$name" >/dev/null || { echo "thryx: could not remove the existing $name; remove it with 'claude mcp remove $name --scope <scope>'" >&2; exit 1; }
      echo "Removed the existing $name."
    fi
    helper="printf '{\"Authorization\": \"Bearer %s\"}' \"\$$var\""
    json=$(jq -nc --arg url "$url" --arg helper "$helper" '{type: "http", url: $url, headersHelper: $helper}') || exit 1
    claude mcp add-json --scope user "$name" "$json" >/dev/null || { echo "thryx: claude mcp add-json failed for $name" >&2; exit 1; }
    echo "Connected $name ($url) at user scope; its token comes from \$$var. It lists $lists. It sends the token as a bearer header instead of signing in."
    echo "Restart Claude Code to load its tools; /mcp then shows whether it connected."
  elif [ "$client" = codex ]; then
    command -v codex >/dev/null 2>&1 || { echo "thryx: the codex command was not found" >&2; exit 1; }
    if codex mcp get "$name" >/dev/null 2>&1 && ! $replace; then
      echo "$name is already configured in Codex; use --replace to change its URL or token variable."
      finish
      exit
    fi
    codex mcp add "$name" --url "$url" --bearer-token-env-var "$var" >/dev/null \
      || { echo "thryx: codex mcp add failed for $name" >&2; exit 1; }
    echo "Configured $name ($url) in Codex; its token comes from \$$var. It lists $lists. It sends the token as a bearer header instead of signing in."
    echo "Set $var outside the chat before starting Codex. $mint"
    echo "Start a new Codex session; /mcp shows whether the server connected."
  else
    echo "thryx: Grok OAuth does not take --token-var. Add the server without a bearer header, or set headers yourself for an unattended token." >&2
    exit 2
  fi
  echo "Add 'ThryX workspace: <slug>' to a repository's CLAUDE.md or AGENTS.md if it belongs to one workspace; the agent passes that slug as workspace on each call."
  finish
  exit
fi

if [ "$client" = grok ]; then
  configure_grok
  echo "Add 'ThryX workspace: <slug>' to a repository's AGENTS.md if it belongs to one workspace; the agent passes that slug as workspace on each call."
  finish
  exit
fi

if [ "$client" = codex ]; then
  command -v codex >/dev/null 2>&1 || { echo "thryx: the codex command was not found" >&2; exit 1; }
  if codex mcp get "$name" >/dev/null 2>&1 && ! $replace; then
    echo "$name is already configured in Codex. If it still sends a bearer token, run this again with --replace. Otherwise run 'codex mcp login $name' and sign in."
    finish
    exit
  fi
  echo "Codex will open a browser to sign in to ThryX. Choose the workspaces this connection may reach."
  codex mcp add "$name" --url "$url" >/dev/null \
    || { echo "thryx: codex mcp add failed for $name" >&2; exit 1; }
  echo "Configured $name ($url) in Codex with OAuth. It lists $lists."
  echo "If the browser did not open, run 'codex mcp login $name'."
  echo "Start a new Codex session; /mcp shows whether the server connected."
else
  command -v claude >/dev/null 2>&1 || { echo "thryx: the claude command was not found" >&2; exit 1; }
  if claude mcp get "$name" >/dev/null 2>&1 && ! $replace; then
    echo "$name is already configured. If it still sends an Authorization header, run this again with --replace. Otherwise restart Claude Code, run /mcp, select $name, and choose Authenticate."
    finish
    exit
  fi
  if claude mcp get "$name" >/dev/null 2>&1 && $replace; then
    claude mcp remove "$name" >/dev/null || { echo "thryx: could not remove the existing $name; remove it with 'claude mcp remove $name --scope <scope>'" >&2; exit 1; }
    echo "Removed the existing $name."
  fi
  claude mcp add --scope user --transport http "$name" "$url" >/dev/null \
    || { echo "thryx: claude mcp add failed for $name" >&2; exit 1; }
  echo "Connected $name ($url) at user scope with OAuth. It lists $lists."
  echo "Restart Claude Code, run /mcp, select $name, and choose Authenticate. Sign in to ThryX and choose the workspaces this connection may reach."
fi
echo "Add 'ThryX workspace: <slug>' to a repository's CLAUDE.md or AGENTS.md if it belongs to one workspace; the agent passes that slug as workspace on each call."
finish
