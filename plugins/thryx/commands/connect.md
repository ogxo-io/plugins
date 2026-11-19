---
description: Connect ThryX as one OAuth MCP server that reaches every workspace the sign-in allows
argument-hint: "[--token-var NAME] [--replace] [--clean-old]"
allowed-tools: Read, Bash(bash *connect.sh*)
---

Read `${CLAUDE_PLUGIN_ROOT}/skills/connect/SKILL.md` and follow its Claude
Code section. The host is Claude Code, so pass `--client claude`, and the
script is `${CLAUDE_PLUGIN_ROOT}/scripts/connect.sh`.
Treat `$ARGUMENTS` as connection flags.
