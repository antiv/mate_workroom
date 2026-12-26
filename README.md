# MATE Workroom

[![Release](https://img.shields.io/github/v/release/antiv/mate_workroom?style=flat-square&color=3b82f6)](https://github.com/antiv/mate_workroom/releases)
[![License](https://img.shields.io/badge/License-Apache_2.0-blue.svg?style=flat-square)](LICENSE)
[![Platforms](https://img.shields.io/badge/platforms-macOS%20%7C%20Windows%20%7C%20Linux-2ea44f?style=flat-square)](https://github.com/antiv/mate_workroom/releases)
[![Flutter](https://img.shields.io/badge/Flutter-3.50-02569B?style=flat-square&logo=flutter&logoColor=white)](https://flutter.dev)

Standalone cross-platform desktop (macOS, Windows, Linux) and mobile-ready (iOS, Android) client for **MATE 2.3+** AI Agent servers, built with Flutter.

---

## Screenshots

### Multi-Agent Chat, Sub-Agent Handoffs & Local Tools (Dark Theme)
![MATE Workroom Chat](docs/screenshots/chat-dark.png)

### Split-Screen Code Editor, Syntax Highlighting & Local Run
![MATE Workroom Split Code Editor](docs/screenshots/code-editor-dark.png)

### Multi-Server Sign-In (Light Theme)
![MATE Workroom Connect Screen](docs/screenshots/connect-light.png)

---

## Features

- **Multi-Server, Workspace & Usage Analytics**
  - Connect to multiple MATE 2.3+ servers with OAuth 2.0 PKCE (`S256`) loopback sign-in and single-flight token refresh.
  - Switch workspaces seamlessly (`X-MATE-Workspace`), manage signed-in devices (**Connected Apps**), and inspect **My Usage, Cost & Active Rate Limits** (`24h / 7d / 30d`).
  - **Automated In-App Self-Updater**: downloads the OS release bundle with live progress, atomically replaces the app, and restarts automatically (macOS `.dmg`, Windows `.zip`, Linux `.tar.gz`).
- **OpenCode-Style Live Context Inspector**
  - Top-bar circular token ring (`%` + compact count) opening a resizable **Context** panel integrated with `GET /api/client/context`.
  - Shows exact model & context window, cache hit %, remaining turns/tokens before compaction, turn-by-turn growth chart (`Added` / `Total` / `Cache`), treemap breakdown, **Session** & **Setup & rules** (`System`, `Tool catalog`, `MCP`, `Skills`, `Memories`, `Client tools`, `AGENTS.md`), and `Raw` JSON export.
- **Coding Agent Suite, Git-Style Diffs & Changes Panel**
  - Quick **Project Folder Switcher** in the collapsible left sidebar (`AGENTS` and `RECENT CHATS` collapse dynamically).
  - Full local coding toolset (up to 35 rounds/turn): `local_find_files`, `local_grep`, line-range `local_read_file`, surgical `local_edit_file`, `local_write_file`, `local_list_directory`, `local_run_code`, and `local_run_command` (shell execution with explicit per-call approval and output mirrored to the Terminal).
  - **Git-Style File Diff & Discard Changes**: automatic `+N / -M` added/removed line highlighting with 1-click **Keep** or **Discard** (revert on disk), plus a multi-file **Changes & Git** panel (`git status` + `HEAD` diff, **Keep all** / **Discard all**).
  - **`@` File Mentions** autocomplete in the chat composer and automatic **`AGENTS.md` / `CLAUDE.md`** project rules injection on new sessions.
- **Create, Edit & Delete Agents with AI Helper (`v1.8`)**
  - Workspace admins can create new root agents directly from the sidebar (`+` next to **AGENTS**) or via **Command Palette** (`⌘K` / `Ctrl+K` → *Create new agent*), and edit or delete the active agent (`tune` icon) — with an integrated **AI Agent Helper** (`POST /dashboard/api/agents/generate`) that drafts name, model, description, system instruction, and matching workspace skills.
  - Built-in **Allow Local Tools (`client_tools`)** toggle, safe **Delete** confirmation (with optional template folder cleanup), and automatic folder creation + live ADK reload (`create-folder` → `reinitialize`) so newly created agents are ready to chat immediately without restarting MATE.
- **Handed Over Inbox, Live Notifications & Operator Chat (`v1.9`)**
  - Dedicated **Handed over** sidebar inbox (shown when `can_operate` is enabled on MATE 2.5+ servers) with waiting/taken/all views, conversation history, **Take**, operator replies (with clear `409` conflict, `422` guardrail block, and `not_delivered` platform refusal messages), and **Hand back to the agent**.
  - Live SSE notification stream (`GET /api/client/notifications/stream`) with `event: end` reconnection and automatic 45s polling fallback on `429` or pre-2.5 servers.
  - Distinct human **Operator** message styling (`customMetadata.mate_operator`) directly inside the user's own chat.
- **MATE Skills Manager, `/skill` Autocomplete & Approval Rule Reasons (`v1.9`)**
  - Manage workspace skills directly in desktop (**Skills** sidebar view): browse/install from the built-in **MATE Catalog**, create/edit `SKILL.md` versions, **AI Generate** drafts, auto-assign new skills to your active agent, and assign/unassign skills across any workspace agent.
  - Keyboard-navigable **`/skill`** autocomplete popup in the chat composer backed by `GET /api/client/skills?agent=` (works for all workspace members) and always-visible inline **`Used skill: <name>`** badges in chat.
  - Inline approval cards and **Approvals Inbox** surface MATE `client_tool_rules` reasons (`mateAsk`) clearly before you approve or reject.
- **Agent Memories & Opt-In Local Folder Knowledge Source (`v1.9`)**
  - **Memories** view (`GET/DELETE /api/client/memories`) to inspect and delete stored agent facts and user profile items per agent or workspace-wide.
  - **Local Folder Knowledge** view (`/api/client/knowledge/sources`) to opt in a local folder with explicit pre-upload consent, SHA-256 manifest diffing, batched uploads (UTF-8, Markdown, code, PDF, DOCX/XLSX/PPTX), and private vs. project-sharing controls.
- **Paged Session List & Reliable Automations (`v1.9`)**
  - Loads 20 sessions at a time via MATE 2.6's paged `/dashboard/api/workroom/sessions` route with infinite scroll and automatic `404` fallback for older servers, keeping the list in place when switching sessions.
  - Scheduled **Automations** now report **`Waiting for approval`** with the pending tool name and link straight to the session when a tool requires confirmation.
- **Interactive PTY Terminal, Editable Canvas & MCP Studio**
  - Multi-tab interactive **PTY Terminal** (`⌘J` / `Ctrl+J`) supporting macOS, Linux, PowerShell, and Windows CMD.
  - **Editable Canvas & Live Preview** (`⌘E` / `Ctrl+E`) for Markdown, HTML, SVG, Mermaid, and JSON.
  - **MCP Studio**: local `stdio` + remote Streamable HTTP MCP servers, custom `env` variables, live logs, categorized catalog, and 1-click import from `claude_desktop_config.json`.
  - **Document Preview, Code Editor & Embedded Browser**: visual PDFKit pages, DOCX/XLSX/PPTX/Markdown/images, syntax-highlighted Code Editor (`⌘S`, **Run ▶**), clickable `http://localhost:...` links opening directly in the cross-platform Embedded Browser, and `↑` / `↓` prompt history in the composer.
- **Human-in-the-Loop Approvals, Automations & Desktop Integration**
  - Inline approval cards, **Approvals Inbox** with live countdowns, local **Automations** scheduler (read-only sandboxed), **System Tray** quick actions, and macOS **`⌥Space`** global summon hotkey.
  - Built-in **Onboarding & Help Center** (`?` button) with guide, shortcuts, and ready-to-try demo prompts.

## Showcase Agent Template

A ready-to-import multi-agent template for MATE 2.3+ is included in [`docs/mate-desktop-showcase.json`](docs/mate-desktop-showcase.json) (see [`docs/mate-desktop-showcase.md`](docs/mate-desktop-showcase.md) for setup and demo prompts). Any agent named `mate_desktop_showcase*` is automatically pre-selected when connecting to a server for the first time.

## Releases & CI/CD

Pre-built binaries are published on the [GitHub Releases](https://github.com/antiv/mate_workroom/releases) page:
- **macOS** (`MATE-Workroom-macos.dmg`) — signed & Apple notarized
- **Windows** (`MATE-Workroom-windows-x64.zip`) — portable x64 bundle (extract & run `mate_desktop.exe`)
- **Linux** (`MATE-Workroom-linux-x64.tar.gz`) — x64 bundle with Ayatana AppIndicator libs included

Pushing a version tag (`v*`) triggers [`.github/workflows/release.yml`](.github/workflows/release.yml), which runs `flutter analyze`, `flutter test`, and the live Docker **MATE Server Contract E2E** suite against `ghcr.io/antiv/mate:latest`, then builds all three platforms, signs & notarizes macOS, and publishes the GitHub Release automatically. Pull requests and `main` pushes also run [`.github/workflows/ci.yml`](.github/workflows/ci.yml).

## Development

This project uses [FVM](https://fvm.app/) pinned to Flutter `3.50.1` (`.fvmrc`).

```bash
# Install dependencies
fvm flutter pub get

# Run static analysis & tests
fvm flutter analyze --no-fatal-infos
fvm flutter test

# Run locally on macOS / Windows / Linux
fvm flutter run -d macos
```

See [`docs/packaging.md`](docs/packaging.md) and [`docs/roadmap.md`](docs/roadmap.md) for packaging details and architecture notes.

## License

Licensed under the [Apache License 2.0](LICENSE) — the same license as MATE.
