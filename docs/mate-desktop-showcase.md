# MATE Desktop Showcase Agent Template

Gotova multi-agent definicija ([mate-desktop-showcase.json](mate-desktop-showcase.json)) za **MATE 2.3+**, napravljena da u jednoj sesiji prikaže sve mogućnosti kombinacije **MATE server + MATE Desktop v1.3**.

## Kako importovati u MATE

1. Kopiraj [mate-desktop-showcase.json](mate-desktop-showcase.json) u MATE server folder za template-e:
   ```bash
   cp docs/mate-desktop-showcase.json /path/to/mate/templates/agent_templates/mate-desktop-showcase.json
   ```
2. Otvori MATE Dashboard → **Templates** (`/dashboard/templates`), pronađi **MATE Desktop Showcase** i klikni **Import**.
3. U **MATE Desktop** aplikaciji osveži listu agenata (`↻`) i izaberi `mate_desktop_showcase_root` (ili `showcase_root`).
4. Uključi **Local tools**, dodaj jedan radni folder (i po želji uključi **Local Code Executor**).

## Šta uključuje

- **`showcase_root`** (`client_tools: true`, `google_search: true`, `expose_as_model: true`):
  - Koristi lokalne alate za fajlove (`local_list_directory`, `local_read_file`, `local_write_file`), `local_run_code`, `get_local_time` i povezane MCP servere.
  - Formatira lokalne fajlove u backticks (klikabilni za 1-klik **Document Preview / Code Editor**).
  - Delegira dublju pretragu i kodiranje pod-agentima za prikaz **Live Sub-Agent Handoff** badge-a.
- **`showcase_researcher`**: specijalizovan za web pretragu sa `https://` izvorima koji se otvaraju direktno u **ugrađenom Browseru**.
- **`showcase_coder`**: specijalizovan za self-contained `html` / `svg` blokove (**Live Preview** na 1 klik) i skripte za **Code Editor Run ▶** / lokalni Code Executor.

## 5 demo promptova za prezentaciju

1. **Lokalni fajlovi + Document Preview:**
   > *"Izlistaj fajlove u mom radnom folderu, pročitaj najnoviji dokument i napravi kratak sažetak u novom `sazetak.pdf` fajlu."*
2. **Live HTML/SVG Preview:**
   > *"Napravi interaktivni kalkulator troškova LLM tokena u jednom HTML fajlu koji mogu odmah da vidim u Preview-u."*
3. **Sub-Agent Handoff + Embedded Browser:**
   > *"Istraži najnovije vesti o Model Context Protocol-u i daj mi direktne linkove na zvanične izvore."*
4. **Opt-in Code Executor + Code Editor:**
   > *"Napiši kratku Python skriptu `analiza.py` u mom folderu koja računa statistiku i pokreni je da vidimo rezultat."*
5. **Screenshot / Drag & Drop:**
   > Klikni ikonu **Screenshot** u composer-u, obeleži deo ekrana i pitaj: *"Šta vidiš na ovoj slici i kako da poboljšam ovaj UI?"*
