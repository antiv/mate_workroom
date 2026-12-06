# Plan implementacije: MATE Desktop (Flutter)

Ovaj plan razrađuje implementaciju samostalne **MATE Desktop** aplikacije u Flutter-u na osnovu ideje iz `/Users/ivanantonijevic/.claude/plans/mate-desktop.md` i verifikovanog serverskog ugovora u lokalnom MATE 2.3 repozitorijumu (`/Users/ivanantonijevic/development/bt/adk/mate/docs/dev/app-sign-in.md` i `client-contract.md`).

## Potvrđene odluke

- **Folder i Dart paket:** `/Users/ivanantonijevic/development/mate_desktop` (`mate_desktop`)
- **Bundle / Application ID:** `rs.antonijevic.mate.desktop`
- **Flutter SDK:** uvek koristiti **FVM** sa najnovijom stabilnom verzijom Flutter-a (`fvm install stable && fvm use stable`)
- **State management:** `flutter_riverpod`
- **Primarna platforma za Fazu 0:** macOS (uz generisan Windows i Linux scaffolding za Fazu 1)

---

## 1. Verifikovan serverski ugovor (MATE 2.3)

Lokalni MATE 2.3 server ima implementirano (`contract: 1`, `features: ["app_sign_in", "client_tools", "notifications"]`):

| Oblast | Serverske rute i pravila |
|---|---|
| **Otkrivanje servera** | `GET /api/client/info` (bez prijave) → `version`, `contract`, `features`. 404 znači stari server (< 2.3). |
| **Prijava (OAuth2 + PKCE)** | `GET /auth/app/authorize` (`S256`, `redirect_uri` isključivo `http://127.0.0.1:<port>/...` ili `[::1]`, nikad `localhost`) → `POST /auth/app/token` (code exchange i rotirajući `refresh_token` sa 10s grace periodom) → `POST /auth/app/revoke`. |
| **Identitet i workspace** | `GET /api/client/me`, `GET /dashboard/api/workspaces`. Svaki zahtev šalje `Authorization: Bearer mate_at_...` i `X-MATE-Workspace: <id>`. |
| **Agenti i sesije** | `GET /dashboard/api/palette` (dozvoljeni agenti + 20 najnovijih sesija), `/apps/{agent}/users/{user_id}/sessions*`, `POST /dashboard/api/workroom/title`. |
| **Chat i prilozi** | `POST /run_sse` (SSE stream), prilozi kao base64 `inline_data`, artefakti preko `actions.artifactDelta` → `GET /api/widget/artifacts/{agent}/{user_id}/{session_id}/{name}/{version}`. |
| **Klijentski alati** | `client_tools` na `/run_sse` (≤ 64 alata, ≤ 16 KB/šema, ≤ 256 KB rezultat). Pauza preko `functionCall` + `longRunningToolIds`, nastavak sa `function_response`. Dozvoljeno samo agentima sa `client_tools: true` (inače 403). |
| **Approvals** | Inline u chatu (`adk_request_confirmation` → `{"confirmed": true/false}`), sinhronizacija preko `GET /dashboard/api/approvals/chat`, Inbox preko `GET /dashboard/api/approvals?status=pending&inbox=true` i `POST /dashboard/api/approvals/{id}/decide`. |
| **Notifikacije** | `GET /api/client/notifications?since=<next_since>` (polling na 30–60s; vraća `approvals`, `decisions`, `sessions`; deduplikacija po `id` i `updated_at`). |

---

## 2. Arhitektura aplikacije

```text
lib/
├── main.dart
├── app.dart
├── core/
│   ├── api/
│   │   ├── mate_api_client.dart       # HTTP + Bearer + X-MATE-Workspace + single-flight refresh
│   │   ├── sse_client.dart            # Streaming SSE parser za /run_sse
│   │   └── api_exceptions.dart        # Tipizirane greške (401, 403, 404, 409, 413)
│   ├── auth/
│   │   ├── pkce.dart                  # Verifier (43-128 chars) + S256 challenge
│   │   ├── loopback_auth_flow.dart    # HttpServer na 127.0.0.1:0 + url_launcher
│   │   └── token_storage.dart         # flutter_secure_storage po serverId
│   ├── models/                        # ServerProfile, Workspace, Agent, Session, ChatEvent, Approval...
│   └── storage/                       # Lokalna podešavanja (bez tokena): serveri, MCP config, folderi
├── features/
│   ├── servers/                       # Upravljanje serverima, /api/client/info provera, workspace switcher
│   ├── chat/                          # Sidebar (agenti + sesije), chat view, Markdown, prilozi, artefakti
│   ├── approvals/                     # Inline approval kartice + Inbox ekran
│   ├── notifications/                 # Pozadinski poller (30-60s) + deduplikacija + sistemske notifikacije
│   └── local_tools/                   # Desktop-only: MCP manager, dozvoljeni folderi, approval dijalog
└── platform/
    ├── desktop_shell.dart             # window_manager, tray_manager, auto_updater
    └── platform_capabilities.dart     # Feature flags (desktop vs mobile)
```

- **Single-flight Token Refresh:** `MateApiClient` koristi Completer lock po `serverId` kako paralelni 401 odgovori nikad ne bi okinuli reuse-revocation na serveru.
- **macOS Entitlements:** App Sandbox isključen (zbog pokretanja lokalnih MCP stdio procesa), uz `com.apple.security.network.client` i `com.apple.security.network.server`.

---

## 3. Fazni plan

### Faza 0: Spike i temelji (3–5 dana)
1. Preuzimanje najnovije stabilne verzije Flutter-a preko FVM-a (`fvm install stable && fvm use stable`) i `fvm flutter create --org rs.antonijevic.mate --project-name mate_desktop --platforms=macos,windows,linux .` (uz podešavanje tačnog bundle ID-a `rs.antonijevic.mate.desktop`).
2. Podešavanje macOS entitlements (bez App Sandbox-a) i osnovnih paketa (`flutter_riverpod`, `http`, `flutter_secure_storage`, `url_launcher`, `crypto`, `flutter_markdown_plus`).
3. `MateApiClient` (Bearer + `X-MATE-Workspace` + single-flight refresh) + PKCE loopback login flow (`127.0.0.1:0`) + `GET /api/client/info` i `GET /api/client/me`.
4. Minimalni UI: lista agenata (`/dashboard/api/palette`), kreiranje sesije i streaming chat preko `/run_sse`.
5. MCP stdio spike: poređenje `dart_mcp` i `mcp_dart` na jednom stdio serveru (`@modelcontextprotocol/server-filesystem`) i konačan izbor paketa.
6. Verifikacija: non-admin login, vidljivi samo njegovi agenti, dvosmerna sinhronizacija sesije sa Work Room-om, prototip poziva lokalnog alata kroz `/run_sse`.

### Faza 1: MVP — pun desktop klijent (3–4 nedelje)
1. Više servera i workspace-ova (`X-MATE-Workspace`, sign-out `/auth/app/revoke`, obrada opoziva).
2. Kompletan Chat & Work Room paritet (istorija sesija, brisanje, auto-title, `flutter_markdown_plus`, prilozi `inline_data`, artefakti `artifactDelta`).
3. Approvals: inline kartice u chatu (`adk_request_confirmation`) + sinhronizacija (`/dashboard/api/approvals/chat`) + Inbox ekran.
4. Pozadinski poller `/api/client/notifications?since=...` + `flutter_local_notifications` + `tray_manager` + `window_manager`.
5. Unit/widget testovi, `flutter_distributor` (macOS DMG + notarizacija, Windows, Linux AppImage) i `auto_updater`.

### Faza 2: Lokalni alati i MCP (3–4 nedelje)
1. Konfiguracija i lifecycle lokalnih MCP servera (isključivo lokalni unos, čisto gašenje child procesa).
2. Dozvoljeni folderi sa kanonikalizacijom putanja i symlink zaštitom; terminal komande isključene podrazumevano.
3. `/run_sse` Client Tools petlja (limiti ≤ 64 alata, ≤ 16 KB/šema, ≤ 256 KB rezultat), dijalog za korisničko odobrenje (*Odobri jednom* / *Uvek za sesiju* / *Odbij*), prikaz guardrail ishoda.
4. Security review Faze 2.

### Faza 3: Mobilni klijent — iOS i Android (2–3 nedelje)
- Aktivacija iOS/Android target-a iz iste baze (bez lokalnih alata), adaptivni layout, provera OAuth redirect-a na mobilnim platformama.
