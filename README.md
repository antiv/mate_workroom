# MATE Workroom

Standalone cross-platform desktop (macOS, Windows, Linux) and mobile-ready (iOS, Android) client for **MATE 2.3+** servers, built with Flutter.

## Features

- **Multi-Server & Workspace Support**
  - Connect to multiple MATE 2.3+ servers with OAuth 2.0 PKCE (`S256`) loopback sign-in and single-flight token refresh.
  - Switch workspaces seamlessly (`X-MATE-Workspace`), manage signed-in devices (**Connected Apps**), and inspect **My Usage & Cost** (`24h / 7d / 30d`).
- **Rich Streaming Chat & Multi-Agent UX**
  - Real-time SSE streaming (`/run_sse`) with **Live Sub-Agent Handoff** indicators (`event.author`), automatic session titling, per-session composer drafts, retry on failed messages, and thumbs up/down feedback.
  - Command Palette (`⌘K` / `Ctrl+K`) searching agents, sessions, and server message history.
  - Drag & Drop attachments, clipboard image/file paste (`⌘V`), and macOS interactive **Screenshot** capture (`screencapture -i`).
- **Per-Agent Local Tools, File Explorer & MCP Studio**
  - Saved independently per agent (`serverId::agentName`), with **Ask (Default)** vs **⚡ Turbo (Auto-approve)** approval modes.
  - Symlink-safe local folder access (`local_list_directory`, `local_read_file`, `local_write_file` with Unicode PDF, DOCX, XLSX, PPTX, RTF, and fast `source_path` conversion).
  - Right-side **File Explorer** with persistent folder state, 1-click preview, and mention-in-chat.
  - **MCP Studio**: local `stdio` + remote Streamable HTTP MCP servers, custom `env` variables, live `stderr` logs, built-in presets, and 1-click import from `claude_desktop_config.json`.
  - **Opt-in Local Code Executor** (`python`, `node`, `dart`, `bash`) with strict timeouts and output console.
- **Document Preview, Code Editor & Embedded Browser**
  - Resizable split panels with visual PDFKit pages, DOCX, XLSX/CSV DataTable, PPTX slides, Markdown, images, and a syntax-highlighted **Code Editor** with `⌘S` save and **Run ▶**.
  - **Live HTML / SVG Preview** for both local files and fenced chat code blocks.
  - Built-in **Embedded Browser** (`WKWebView` on macOS/iOS/Android) with URL bar, navigation controls, and "Send URL to chat".
- **Human-in-the-Loop Approvals & Desktop Integration**
  - Inline approval cards, **Approvals Inbox** with live `expires_at` countdowns, background notifications poller, and **System Tray** Quick-Approve/Reject menu.
  - Native macOS global hotkey (**`⌥Space`**) to summon or hide the app from anywhere.
  - Built-in **Onboarding & Help Center** (`?` button) with shortcuts and ready-to-try demo prompts.

## Showcase Agent Template

A ready-to-import multi-agent template for MATE 2.3+ is included in [`docs/mate-desktop-showcase.json`](docs/mate-desktop-showcase.json) (see [`docs/mate-desktop-showcase.md`](docs/mate-desktop-showcase.md) for setup and demo prompts). Any agent named `mate_desktop_showcase*` is automatically pre-selected when connecting to a server for the first time.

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

## Releases & CI/CD

Pre-built binaries are published on the [GitHub Releases](https://github.com/antiv/mate_workroom/releases) page:
- **macOS** (`MATE-Workroom-macos.dmg`)
- **Windows** (`MATE-Workroom-windows-x64.zip`)
- **Linux** (`MATE-Workroom-linux-x64.tar.gz`)

> **macOS note (unsigned builds):** If macOS Gatekeeper blocks the first launch, open **System Settings → Privacy & Security → Open Anyway**, or run:
> ```bash
> xattr -cr "/Applications/MATE Workroom.app"
> ```

Pushing a version tag (`v*`) triggers [`.github/workflows/release.yml`](.github/workflows/release.yml), which runs `flutter analyze` and `flutter test`, builds all three platforms, signs & notarizes macOS when Apple secrets are configured, and publishes the GitHub Release automatically.

See [`docs/packaging.md`](docs/packaging.md) and [`docs/roadmap.md`](docs/roadmap.md) for packaging details and architecture notes.
