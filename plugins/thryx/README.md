# thryx

Connects your agent to your [ThryX](https://app.thryx.io) workspaces over MCP —
searching, creating, and updating issues, planning cycles, keeping the client-facing Roadmap
current, and reading or writing project documents, all against your
live workspace data.

The plugin ships six skills for Claude Code, Codex, and Grok, including `connect`,
`replan`, and `release`. Connect ThryX once; one MCP server, `thryx`,
reaches every workspace the sign-in allows, so one install covers every company
you work with. Every tool call is an HTTP request to `app.thryx.io`.
Sign-in is OAuth: the server is registered with no `Authorization` header.
A bearer header is only the unattended-token fallback.

## What's in it

- **`thryx`**: how the MCP tools behave, covering search before create,
  where a new ticket goes, working a ticket a person handed to the agent,
  batching, which writes need an explicit confirmation, and what isn't
  available over MCP.
- **`connect`**: connects ThryX in either client; in Claude Code,
  `/thryx:connect` runs the same workflow. See below.
- **`replan`**: proposes a cycle replan from every open ticket. In Codex,
  ask to replan the project or select the replan skill; in Claude Code,
  `/thryx:replan [KEY]` runs the same workflow. Tracker writes wait for
  your approval.
- **`release`**: prepares a release from its git tag: reconciles the tag
  with the tracker, assigns the release's tickets, writes its notes and
  promises, then asks before shipping and checks what shipped. In Codex, ask
  to prepare the release; in Claude Code, `/thryx:release [KEY] [version]`.
- **`run-board`**: works a project's open Todo tickets (yours, someone's, or all) in
  waves: it reads the board, plans once and asks once, claims each wave's
  tickets, works them with the host's available subagents (through ogxo-route
  when its workers are available, sequentially when subagents are unavailable), and records each result on the ticket. It stops at
  a checkpoint after a set number of tickets so a long run doesn't pile up in
  one session, and "continue the board" picks the board up again from ticket
  statuses and local branches. Ask for it with "run the board", "work my Todo
  tickets in KEY", or `/thryx:run-board`.
- **`product-management`**: how to do the PM work well once the tools
  are in hand. It covers writing tickets, PRDs, ADRs, and the project
  overview; running standups, weekly reviews, cycle planning and close, a replan
  of every open ticket across the cycles (`/thryx:replan [KEY]`),
  and post-release follow-ups; and keeping the client-facing
  Roadmap (releases, promises with their criteria, and outcomes) true. It reads the repository alongside the
  tracker, and it loads only when you ask for that kind of work.

## Install

### Claude Code

```bash
claude plugin marketplace add ogxo-io/plugins
claude plugin install thryx@ogxo
```

### Codex

```bash
codex plugin marketplace add ogxo-io/plugins
codex plugin add thryx@ogxo
```

For a local checkout, use its absolute path instead of `ogxo-io/plugins`.
After editing the checkout, refresh and reinstall before starting a new session:

```bash
codex plugin marketplace upgrade ogxo
codex plugin add thryx@ogxo
```

Codex discovers all six workflows under `skills/`; use its skill picker or
ask in plain language, for example "connect ThryX" or
"replan project THRY through the December promise". The Claude slash
commands remain wrappers around those shared skills.

## Connect ThryX

ThryX has one MCP endpoint, `https://app.thryx.io/api/v1/mcp`. The plugin
connects it as the server `thryx`, with no `Authorization` header, and the
agent names the workspace on each call. Sign-in is OAuth. On the consent
screen, choose the workspaces and whether the connection may write. The
per-workspace endpoint `/api/v1/mcp/<workspace>` still works for an existing
setup; new setups use the address above. In Claude Code:

```text
/thryx:connect
```

That runs `scripts/connect.sh --client claude`. It adds a user-scope server
with `?tools=all`, so Claude Code lists every tool. Restart Claude Code,
run `/mcp`, select `thryx`, and choose **Authenticate**.

`--replace` swaps an existing `thryx` server, including one that still sends
a bearer token. Earlier versions added one `thryx-<workspace>` server per
workspace. The command lists the entries named `thryx-<workspace>` that
point at `https://app.thryx.io/api/v1/mcp/<workspace>`, and `--clean-old`
removes them (at user scope) once `thryx` is in place. Check with
`list_workspaces` that `thryx` reaches those workspaces first: it does only
if the sign-in included them.

The same server by hand:

```bash
claude mcp add --scope user --transport http thryx 'https://app.thryx.io/api/v1/mcp?tools=all'
```

### Letting handed work run

When you hand a ticket to your agent, it claims the ticket, reports
progress, finishes a review or an investigation with what it found, and
gives the ticket back if it can't finish. Claude Code asks before
each of those writes in the default mode, and auto mode may hold one it
doesn't see you ask for in the session. These five tools act for the
credential of the call, on a hand-off you made to that same credential. To let them
run without a prompt, add them with `/permissions`, or in
`~/.claude/settings.json`:

```json
{
  "permissions": {
    "allow": [
      "mcp__thryx__list_handoffs",
      "mcp__thryx__claim_handoff",
      "mcp__thryx__report_handoff_progress",
      "mcp__thryx__finish_handoff",
      "mcp__thryx__release_handoff"
    ]
  }
}
```

`mcp__thryx__*` or `mcp__thryx__execute_write` would allow every write
the credential can make.

### Codex and Grok

Ask the client to "connect ThryX". The `connect` skill runs:

```bash
bash "<plugin-path>/scripts/connect.sh" --client codex
bash "<plugin-path>/scripts/connect.sh" --client grok
```

Codex gets the default list, a core of twenty tools; the agent finds the
rest with `discover_tools`. `codex mcp add` opens a browser for ThryX
sign-in. If it does not, run `codex mcp login thryx`. Grok writes the same
URL to `~/.grok/config.toml` with no header and opens a browser when the
server connects. Start a new session and check `/mcp`.

`--token-var NAME` is the unattended personal-token fallback for Claude and
Codex. Set the variable outside the chat, in the environment that starts
the client. That entry sends the token as a bearer header instead of
signing in. Never put a literal token in
a committed config file.

See [OpenAI's plugin packaging guidance](https://developers.openai.com/plugins/build/plugins)
for local marketplaces and plugin skill discovery.

### claude.ai and ChatGPT

Connector clients don't use `/thryx:connect`. Add
`https://app.thryx.io/api/v1/mcp` as a custom connector and sign in. The
consent screen is the same one. Revoke or narrow the grant later under
**Account settings → Your agent → Apps you allowed**.

### Which workspace a repository uses

When the connection reaches several workspaces, the `thryx` skill works
out which one the current repository belongs to before it writes anything,
and passes it as `workspace` on each call. Say so once in
the repository's `CLAUDE.md` (or `AGENTS.md`):

```markdown
ThryX workspace: ogxo
```

Without that line, the skill goes by a ticket key found in only one
workspace, and otherwise asks.

## What's not available over MCP

Some of the ThryX server's tools are withheld from the MCP surface:
`web_search`, `fetch_url`, `load_tools`, `split_epic`, `propose_actions`,
`write_note`, and `look_at_attachment`.
`suggest_duplicates` and `semantic_search_issues` appear only when the
workspace has semantic search configured. Trust the list your client shows you.

That is less limiting than it looks. `load_tools` is unnecessary: a
connection lists a core of twenty tools, `discover_tools` finds the rest
by plain-language query or group with their full schemas, and
`execute_read`, `execute_write` and `execute_irreversible` run what it
finds. Claude Code, which defers tool schemas itself, is configured with
`?tools=all` by `/thryx:connect` and lists every tool natively.
`propose_actions` is
the web agent's staging step; over MCP the plugin's skill has the agent
confirm in conversation before it writes instead. Splitting an epic has no
single tool; the skill walks it through the underlying calls and puts the
grouping to you for approval first, which is the judgement the server
withheld the tool to keep. Only
`web_search`, `fetch_url`, and `look_at_attachment`
genuinely need the web app. Personal notes cross an MCP connection only
when their owner switched on "Share with connected agents" for that note
(or the agent created it): `list_notes`, `get_note`, `create_note`,
`update_note` and `delete_note` reach those and no others, and secret
blocks stay hidden. Also, `look_at_attachment` reads files in a web-agent
conversation, of which there is none over MCP. Putting files on a ticket
does work over MCP: `create_issue`, `create_issues`, and `attach_to_issue`
take the file bytes inline.
