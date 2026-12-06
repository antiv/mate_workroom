# Plan razvoja: MATE Desktop (v1.1 → v2.0)

Ovaj dokument nastavlja [implementation-plan.md](implementation-plan.md) nakon završetka Faza 0–3 (`v1.0`) i fokusira se na dva stuba:
1. **Desktop UX paritet** sa vodećim AI desktop klijentima (Claude Desktop, ChatGPT Desktop, Cursor, Raycast).
2. **Iskorišćavanje jedinstvenih prednosti MATE 2.3 bekenda** (multi-agent orkestracija, Human-in-the-Loop Approvals, asinhroni pozadinski tokovi, hibridni lokalni alati sa serverskim guardrail-ovima i ugrađeni feedback/usage/connected-apps API).

---

## Trenutna osnova (`v1.0` — završeno)

- Multi-server + workspace switcher + OAuth 2.0 PKCE + single-flight token refresh.
- Streaming SSE chat, Markdown, prilozi (`inline_data`), artefakti (`artifactDelta`), automatsko imenovanje sesija i pamćenje stanja (prozor, tema, poslednji agent, local tools).
- Inline Approvals (`adk_request_confirmation`) + Approvals Inbox + pozadinski poller (`/api/client/notifications`) + sistemske notifikacije i System Tray.
- Lokalni alati sa symlink zaštitom (`local_list_directory`, `local_read_file` za tekst/PDF/DOCX/XLSX/PPTX/RTF, `local_write_file` sa `source_path` i Unicode PDF/Office podrškom), lokalni stdio + remote Streamable HTTP MCP (`mcp_dart`), dijalog za odobrenje alata.
- Desni **Document Preview** panel (vizuelni PDFKit prikaz, Markdown, Excel/CSV tabela, PPTX slajdovi, DOCX, slike) + klikabilni fajl linkovi u porukama.
- Adaptivni layout i generisani iOS/Android targeti (`rs.antonijevic.mate.desktop`) + macOS Release `.dmg` build na Flutter `3.50.1`.

---

## Jedinstvene MATE prednosti u desktop klijentu

| MATE 2.3 prednost | Desktop feature |
|---|---|
| Multi-agent orkestracija (`event.author` na SSE) | **Live Sub-Agent Handoff** — prikaz putanje delegiranja (`orchestrator → researcher → coder`) i koji pod-agent trenutno radi. |
| Cross-channel Approvals (`triggers`, `inbox`, `expires_at`) | **Quick-Approve iz Tray-a / notifikacije** i odbrojavanje do isteka (`expires_at`) bez otvaranja glavnog prozora. |
| Asinhroni pozadinski tokovi (`/api/client/notifications`) | **Unread Activity** tačkice na sesijama ažuriranim u pozadini + klik na notifikaciju otvara tačnu sesiju. |
| Hibridni lokalni alati + serverski Guardrails & Audit | **Guardrail & Trust indikatori** (`returned` / `redacted` / `blocked`) i oznaka agenata sa `client_tools`. |
| Ugrađene rute za Feedback, Usage i Connected Apps | **Thumbs Up/Down** (`/dashboard/api/feedback`), **My Usage** (`/dashboard/api/usage/logs`), **Connected Apps** (`/dashboard/api/apps`) i **Artifacts Gallery**. |

---

## Verzije i prioriteti

### `v1.1` — Daily Driver + MATE Intelligence
- **Drag & Drop + `⌘V` Paste** slika, screenshot-ova i fajlova direktno u composer.
- **Command Palette (`⌘K`)** sa brzom pretragom agenata, workspace-ova i cele istorije sesija (`/dashboard/api/workroom/sessions/search`) + tastaturne prečice (`⌘N`, `⌘B`, `⌘,`, `⌘F`).
- **Live Sub-Agent Handoff** prikaz u chatu (oznaka aktivnog pod-agenta i putanja delegiranja po `event.author`).
- **Unread tačkice i klikabilne notifikacije** — klik na desktop notifikaciju fokusira prozor i otvara tačnu sesiju ili Inbox.
- **Thumbs Up / Down feedback** na odgovorima asistenta (`/dashboard/api/feedback`).
- **Unapređeni Markdown:** syntax highlighting po jeziku u code blokovima + individualno *Copy code* dugme + lep prikaz rezultata serverskog **Code Executor-a** (stdout, greške, grafikoni).
- **File Explorer za dozvoljene foldere** (kada je uključen *Local tools*): drvo fajlova i podfoldera u bočnom panelu sa 1-klik **Preview** (PDF/DOCX/XLSX/PPTX/MD/kod/slike) i **Ubaci u chat** akcijom.
- **Čišćenje `material_ui` importa** za 0 `info` poruka na Flutter `3.50.1`.

### `v1.2` — Enterprise & Release Ready
- **Connected Apps** u Settings → Account (`GET /dashboard/api/apps`, `DELETE /dashboard/api/apps/{id}`) — pregled i opoziv svih prijavljenih uređaja.
- **My Usage & Cost** pregled u Settings-u (`GET /dashboard/api/usage/logs`).
- **Approval countdown (`expires_at`)** + **Quick-Approve** direktno iz System Tray menija.
- **Globalni hotkey** (npr. `⌥Space`) za trenutno pozivanje/skrivanje aplikacije iz bilo kog prozora.
- **Auto-updater (`auto_updater`)** — Sparkle (macOS) i WinSparkle (Windows).
- **GitHub Actions CI/CD:** automatski build, `codesign` + Apple notarizacija za macOS `.dmg`, Windows `.exe`/`.msix` i Linux `.AppImage`.
- **Offline / Reconnect UX:** čuvanje draft poruke po sesiji, *Retry* na neuspeloj poruci i jasan status konekcije.

### `v1.3` — Agentic Power
- **MCP Studio:** podrška za `env` varijable (bezbedno čuvanje ključeva), live `stderr` logovi za debug MCP servera, gotovi preseti (Filesystem, GitHub, Fetch, Postgres…) i 1-klik import iz `claude_desktop_config.json`.
- **Artifacts Gallery + Editable Canvas + Live Code Preview** u desnom panelu (tabovi: **Preview | Code | Browser | Files**) — live WebView renderovanje HTML/CSS/JS/SVG/Mermaid koda iz chata ili lokalnog `.html` fajla, direktno uređivanje i čuvanje na disk.
- **Ugrađeni Browser** u desnom panelu (WebView sa URL barom, Back/Forward/Reload i dugmetom *Pošalji stranicu agentu*, po ugledu na MATE Work Room).
- **Opcionalni lokalni Code Executor** (isključen podrazumevano, opt-in) — izvršavanje Python/Node/Dart snippet-a lokalno u dozvoljenom folderu uz obavezni approval dijalog, timeout i prikaz stdout/stderr.
- **Screenshot alat** u composer-u (hvatanje dela ekrana ili prozora direktno kao prilog agentu).
- **Guardrail & Trust status** kartice za lokalne alate + opcionalni **Voice input** (diktiranje poruke).

### `v2.0` — Everywhere (iOS & Android produkcija)
- **Mobilni OAuth:** `ASWebAuthenticationSession` (iOS) i Chrome Custom Tabs (Android) umesto loopback servera.
- **Mobilne integracije:** Share Extension (*Share to MATE* iz Safari-ja / Files), push notifikacije za Approvals i biometrijsko zaključavanje (Face ID / Touch ID).
- Objava na TestFlight / App Store i Google Play.
