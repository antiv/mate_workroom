# Faza 0: MCP stdio spike (`dart_mcp` vs `mcp_dart`)

Datum: 2026-12-05  
Testirani MCP server: `npx -y @modelcontextprotocol/server-filesystem` (v2.4.2) nad folderom `docs/`

## Rezultati poređenja

| Kriterijum | `dart_mcp` (`0.5.2`) | `mcp_dart` (`2.4.5`) |
|---|---|---|
| Status paketa | Eksperimentalni (`0.x`, Dart team) | Stabilni (`2.x`) |
| Pregovaran MCP protokol | `2025-11-25` | `2026-07-28` |
| Otkriveni alati (`listTools`) | 16 | 16 |
| Poziv `list_directory` | Uspešan (`implementation-plan.md`) | Uspešan (`implementation-plan.md`) |
| Lifecycle child procesa | Ručni `Process.start` + `process.kill()` | Ugrađen `StdioClientTransport` (čisto gašenje preko zatvaranja `stdin`, exit code 0) |
| Transporti | Samo stdio | Stdio + Streamable HTTP |
| Cancellation / Frame limit | Nema cancellation | Cancellation + 10 MiB podrazumevani frame limit |

## Konačan izbor za Fazu 2

**`mcp_dart` (`^2.4.5`)** — zbog stabilnog API-ja, čistog gašenja stdio child procesa (bitno za desktop lifecycle u Fazi 2), ograničenja veličine okvira, podrške za cancellation i Streamable HTTP ako zatreba kasnije.
