---
name: connect
description: Connect or reconnect ThryX over MCP with OAuth, or with an unattended token variable, and remove old per-workspace entries. Use when ThryX tools are missing or the user asks to set up a ThryX connection.
---

# Connect ThryX

ThryX is one MCP server, `thryx`, at `https://app.thryx.io/api/v1/mcp`. It
needs no workspace name; the agent names one on each call. Sign-in is OAuth.
The server is registered with no `Authorization` header, so the client signs
in; a bearer header or header helper is only the unattended-token fallback.
The person chooses workspaces on the consent screen. Revoke or narrow the
grant under **Account settings → Your agent → Apps you allowed**.

In Claude Code the script is `${CLAUDE_PLUGIN_ROOT}/scripts/connect.sh`;
elsewhere, resolve `../../scripts/connect.sh` relative to this SKILL.md's
directory. Use its absolute path in the commands below. Select the client
from the current host, not from which executables happen to be installed; ask
only if the target client is ambiguous. Show the script's output unchanged.

```bash
bash "<absolute-plugin-path>/scripts/connect.sh" --client claude
bash "<absolute-plugin-path>/scripts/connect.sh" --client codex
bash "<absolute-plugin-path>/scripts/connect.sh" --client grok
```

Flags: `--replace` swaps an existing `thryx` entry, including one that still
sends a bearer token. `--clean-old` removes `thryx-<workspace>` entries whose
URL is `https://app.thryx.io/api/v1/mcp/<workspace>`, and only after `thryx`
is in place. Ask before passing `--clean-old`. `--token-var NAME` is the
unattended personal-token fallback (Claude and Codex only). Validate `NAME`
against `^[A-Za-z_][A-Za-z0-9_]*$` before inserting it into a shell command,
and quote it. The script names the variable and does not read it.

## Claude Code

Adds the server at user scope with `?tools=all`, which lists every tool.
Restart Claude Code, run `/mcp`, select `thryx`, and choose **Authenticate**.

### Letting handed work run

Claude Code asks before each MCP write in the default mode, and auto mode
may hold a write it doesn't see the user ask for, so an agent working a
ticket handed to it can stop at the claim. The agent side of a hand-off is
narrow: `claim_handoff`, `report_handoff_progress`, `finish_handoff`, and
`release_handoff` act for the credential of the call, on a hand-off the
person made to that same credential. After connecting, offer the user these
allow rules:

```text
mcp__thryx__list_handoffs
mcp__thryx__claim_handoff
mcp__thryx__report_handoff_progress
mcp__thryx__finish_handoff
mcp__thryx__release_handoff
```

The user adds them with `/permissions` or under `permissions.allow` in
`~/.claude/settings.json`; don't edit their permission settings yourself.
Don't suggest `mcp__thryx__*` or `mcp__thryx__execute_write`: those allow
every write the credential can make.

## Codex

Adds `https://app.thryx.io/api/v1/mcp`. Codex gets the default list, a core
of twenty tools; the agent finds the rest with `discover_tools`. The add
opens a browser for ThryX sign-in. If it does not, run `codex mcp login thryx`.
Start a new Codex session and check `/mcp`.

## Grok

Writes `[mcp_servers.thryx]` in `~/.grok/config.toml` with that same URL and
`enabled = true`, and no header. Grok gets the same core list as Codex.
Start a new Grok session. Grok opens a browser when the server connects.
`--replace` removes a bearer header or `headers_helper` on that server.

## Unattended token

For a client that cannot complete OAuth, pass `--token-var NAME` to Claude
or Codex. The person sets that variable outside the chat, in the environment
that starts the client, to a token minted under **Account settings → Your
agent → + New token**, choosing **Any workspace I belong to**. A token for
one workspace reaches only that workspace. Do not ask for a token in the
conversation or read, print, or echo a token or its variable. Do not put a
literal token in a command, a config file, a ticket, or a repository file.

## Old per-workspace entries

Earlier versions added one server per workspace. Once `thryx` is configured,
the script lists those entries. `--clean-old` removes them (in Claude Code,
at user scope only). Have the person confirm after a restart that
`list_workspaces` on `thryx` shows those workspaces: it does only if the
sign-in included them.

## Connector clients

claude.ai and ChatGPT do not use this skill. Add
`https://app.thryx.io/api/v1/mcp` as a custom connector and sign in. The
consent screen is the same one.
