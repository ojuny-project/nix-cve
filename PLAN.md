# nix-cve plan

Web panel that continuously scans the NixOS configurations of registered public
flakes for vulnerabilities and shows the results per flake.

This plan supersedes the staged outline in `DRAFT.md`. The main change: we do
**not** build our own CVE database, package mapping or version matching. The
Nix ecosystem already has tools for that; we write the glue around them.

## Implementation status

- **M0 – Foundation:** done.
- **M1 – Scan engine CLI:** done.
- **M2 – Worker, DB and diffs:** done.
- **M3 – Web panel and PAM:** done.
- **M4 – NixOS module and ojuny integration:** done.
- **M5 – Optional mitigation assistance:** done.

Registered flakes are scanned for every `nixosConfigurations.<host>` they expose
(multi-host scanning); the panel groups findings per host and lists each
registered flake directly in the sidebar.

---

## 1. Goal and scope

- Register public flakes by git URL from a web panel.
- Scan every `nixosConfigurations.<host>` output a flake exposes (multi-host
  scanning).
- Show, per host: open findings, severity distribution, affected package,
  exposure hints, and mitigation information.
- Authenticate against the server's PAM accounts; `wheel` (configurable) may
  add and configure flakes. Optional global anonymous read-only mode.
- Install on a NixOS server with one flake input and one NixOS module.
- Integrate optionally into the ojuny home server template.

### Non-goals

- Private flakes, local paths, or flakes that are not public.
- Non-NixOS outputs (`packages`, `devShells`, home-manager, ...).
- Our own CVE/OSV/GHSA ingestion, CPE mapping, or version comparison.
- Per-user flake ownership or multi-tenant data. All authenticated users share
  one server-wide flake list.
- Automatically applying mitigations to a running system.
- Building a general "is this configuration exploitable" oracle.

---

## 2. Design principles

1. **Outsource matching.** Use `vulnxscan` (sbomnix) as the scan engine. It
   already wraps Grype, OSV and Vulnix, aggregates findings, filters patched
   packages, applies a whitelist and emits CSV/SARIF/evidence JSON.
2. **Glue, not reimplementation.** Our code owns: flake registry, safe Nix
   execution, scheduling, artifact storage, findings index, whitelist
   management, exposure hints, auth and UI.
3. **One binary, one state directory.** Rust + axum + SQLite. No Postgres,
   Redis, Celery or Airflow.
4. **Match ojuny conventions.** Rust/axum/tokio, `pam-client`, and a NixOS
   module shaped like `services.nix-web-gui` (loopback by default, allowed
   groups, PAM service, explicit `allowRemote`).
5. **Treat flakes as hostile.** Fetch with network, evaluate without network,
   never evaluate in the web process, run under a dedicated unprivileged user
   with systemd hardening.
6. **Raw artifacts are the source of truth.** Store SBOM/CSV/SARIF/evidence on
   disk; the database is an index that can be rebuilt.
7. **Pin the tools.** `nix`, `sbomnix`/`vulnxscan`, `vulnix` and `grype` are
   flake inputs. Their output formats are our contract; parse CSV/SARIF/JSON,
   never console output.

---

## 3. Architecture

```
                 ┌──────────────────────────────────────────┐
  browser ──────▶│ axum web app                             │
                 │  PAM sessions · CSRF · roles · HTMX UI   │
                 └───────────────┬──────────────────────────┘
                                 │
                          ┌──────▼───────┐
                          │   SQLite     │  flakes, scans, findings,
                          │  (sqlx)      │  dismissals, settings, sessions
                          └──────┬───────┘
                                 │
                 ┌───────────────▼──────────────────────────┐
                 │ worker loop (single process, DB lock)    │
                 │  schedule → scan → parse → record diff   │
                 └───────────────┬──────────────────────────┘
                                 │ subprocess (never in web process)
                 ┌───────────────▼──────────────────────────┐
                 │ Nix execution sandbox                    │
                 │  nix flake lock/metadata   (network)     │
                 │  nix eval --offline …      (no network)  │
                 │  vulnxscan <toplevel>      (scan/build)  │
                 └───────────────┬──────────────────────────┘
                                 │
                 ┌───────────────▼──────────────────────────┐
                 │ /var/lib/nix-cve                         │
                 │  flakes/<id>/scans/<id>/{sbom,vulns,…}   │
                 └──────────────────────────────────────────┘
```

Processes:

- `nix-cve serve` – web panel and API.
- `nix-cve worker` – scheduler and scan runner.
- `nix-cve scan <flake-url>` – manual one-shot scan of every host.
- `nix-cve admin …` – optional CLI for settings and whitelist import/export.

Deployment: two systemd services (`nix-cve.service`, `nix-cve-worker.service`)
from one package, plus `StateDirectory=nix-cve`.

---

## 4. Stack

| Layer | Choice | Why |
|---|---|---|
| Language | Rust 2021 | Same ecosystem as ojuny and `nix-web-gui`. |
| Web | axum 0.8 + tokio | Matches `nix-web-gui`; small and well understood. |
| Auth | `pam-client` + server-side sessions | Same PAM pattern as `nix-web-gui`. |
| DB | SQLite via sqlx (WAL) | Zero extra services; single-server scale. |
| Templates | Askama (or Maud) + HTMX | No Node build in the Nix packaging path. |
| Scan engine | `vulnxscan` from sbomnix | Already runs sbomnix + Grype + OSV + Vulnix. |
| Nix | `nix` CLI (flakes enabled) | Official evaluation/closure interface. |
| Logging | `tracing` → journald | Standard systemd observability. |

If ojuny later wants to share UI components, the frontend can move to Svelte
without changing the backend or data model.

---

## 5. Upstream tools and responsibilities

| Tool | What it gives us | How we use it |
|---|---|---|
| `nix` | flake lock/metadata, evaluation, builds, closures | `nix flake metadata/lock`, `nix eval`, `nix path-info`, `nix build` |
| `sbomnix` | SBOM from flake/store path, nixpkgs metadata, CPE/PURL enrichment | invoked by `vulnxscan`; raw SBOM kept |
| `vulnxscan` | sbomnix + Grype + OSV + Vulnix, cross-scanner dedupe, patch filtering, whitelist, CSV/SARIF/evidence JSON, `vulnxscan-diff` | the scan command |
| `vulnix` | Nix-aware NVD/CPE matching, patch-name detection, whitelist | via `vulnxscan` |
| Grype | vulnerability DB and matching (NVD, distro, GHSA, KEV/EPSS) | via `vulnxscan` |
| OSV | ecosystem advisories | via `vulnxscan` |
| nix-security-tracker | Nixpkgs CVE↔package linkage, per-package Atom feeds | optional enrichment: link findings to tracker pages; optional feed subscription |
| `nix-cleaner` (ojuny) | store cleanup | optional gc-root/cleanup integration |

Notes and limits:

- `vulnxscan` on a Nix target scans the **runtime** closure by default, which
  requires building the target. We accept that cost and cache by store path.
- `vulnix`'s package mapping is heuristic and produces false positives; the
  whitelist is the intended remedy.
- The `vulnxscan` OSV client queries without an ecosystem (Nix is not an OSV
  ecosystem), so OSV findings can include false positives.
- nix-security-tracker has no documented bulk export. Do not scrape its
  database; use its stable links and, if needed, contribute an export endpoint
  upstream.

---

## 6. Data model

SQLite, migrations via sqlx.

```sql
flake(
  id            INTEGER PRIMARY KEY,
  url           TEXT NOT NULL UNIQUE,   -- normalized public flake URL
  added_by      TEXT NOT NULL,          -- PAM username
  lock_json     TEXT,                  -- flake.lock at last scan
  lock_hash     TEXT,
  enabled       INTEGER NOT NULL DEFAULT 1,
  created_at    TEXT NOT NULL
)

scan(
  id            INTEGER PRIMARY KEY,
  flake_id      INTEGER NOT NULL REFERENCES flake(id) ON DELETE CASCADE,
  host          TEXT NOT NULL,          -- nixosConfigurations.<host>
  lock_hash     TEXT,
  trigger       TEXT NOT NULL,          -- schedule | manual
  status        TEXT NOT NULL,          -- queued | running | ok | failed | cancelled
  started_at    TEXT,
  finished_at   TEXT,
  artifacts_dir TEXT,                  -- scan-relative path
  error         TEXT
)

finding(
  scan_id       INTEGER NOT NULL REFERENCES scan(id) ON DELETE CASCADE,
  vuln_id       TEXT NOT NULL,
  package       TEXT NOT NULL,
  version       TEXT NOT NULL,
  severity      REAL,                  -- numeric CVSS when available
  severity_label TEXT,                 -- critical | high | medium | low | unknown
  scanners      TEXT NOT NULL,          -- comma-joined: grype,osv,vulnix
  url           TEXT,
  fix_state     TEXT,
  fix_versions  TEXT,
  patch_state   TEXT,
  whitelisted   INTEGER NOT NULL DEFAULT 0,
  whitelist_comment TEXT,
  PRIMARY KEY (scan_id, vuln_id, package, version)
)

dismissal(
  id            INTEGER PRIMARY KEY,
  flake_id      INTEGER NOT NULL REFERENCES flake(id) ON DELETE CASCADE,
  vuln_id       TEXT NOT NULL,
  package       TEXT,
  comment       TEXT NOT NULL,
  created_by    TEXT NOT NULL,
  expires_at    TEXT
)

setting(key TEXT PRIMARY KEY, value TEXT NOT NULL)
session(id TEXT PRIMARY KEY, username TEXT, groups TEXT, csrf TEXT,
        created_at TEXT, expires_at TEXT)
job_run(id INTEGER PRIMARY KEY, kind TEXT, started_at TEXT, finished_at TEXT,
        status TEXT, stats TEXT)
```

Settings keys: `scan_interval`, `max_concurrent_scans`, `anonymous_view`,
`allowed_groups` (read-only mirror of the module default), `retention_scans`.

Artifacts:

```
/var/lib/nix-cve/flakes/<flake_id>/scans/<scan_id>/
  metadata.json      # url, host, lock hash, nix revision, tool versions
  sbom.cdx.json
  vulns.csv
  vulns.sarif
  evidence.json
  scan.log
```

---

## 7. Scan pipeline

### 7.1 Registration

- Accept only public flake references: `github:…`, `git+https://…`, `https://…`
  (and `gitlab:` if desired). Reject `path:`, `file:`, `git+file:`, `ssh:`,
  dirty trees, and local directories.
- Canonicalize the URL; reject duplicates.
- Resolve `nix flake metadata --json` and require at least one
  `nixosConfigurations.<host>`; scan every host the flake exposes.
- Record the flake in the DB.

### 7.2 Execution phases

1. **Fetch (network allowed)**
   `nix flake lock` / `nix flake metadata` as the `nix-cve` user.
   Timeout and output-size limits; no evaluation of the flake yet.
2. **Evaluate (no network)**
   `nix eval --offline .#nixosConfigurations.<host>.config.system.build.toplevel.drvPath`
   with `--option allow-import-from-derivation false`.
   If Nix reports that evaluation needs import-from-derivation (for example
   stylix generating assets), the same offline evaluation is retried with IFD
   enabled. Any other evaluation error is returned unchanged.
   Hardened systemd unit: dedicated `nix-cve` user, `PrivateTmp`,
   `ProtectHome`, `ProtectSystem=strict` except the state dir, `NoNewPrivileges`,
   `MemoryMax`, `CPUQuota`, `TimeoutStopSec`.
   This is the untrusted-code phase; it must not see secrets, the web process,
   or the network.
3. **Build + scan**
   `vulnxscan .#nixosConfigurations.<host>.config.system.build.toplevel`
   with `--whitelist <exported dismissals>` and `--format sarif --evidence-out`.
   Nix sandbox handles builds; substituters may be used. Keep a gc root per
   flake so the closure stays available.
4. **Parse**
   Read `vulns.csv` (primary), `vulns.sarif` (fingerprints/fix data) and
   `evidence.json` (patch evidence). Insert `finding` rows. Never parse console
   output.

Concurrency is 1 by default (`max_concurrent_scans`), because builds are heavy.

### 7.3 Scheduling

- One worker process; interval per flake (global default, per-flake override).
- Overlap protection via a DB lease row; stale leases expire.
- Retry with backoff on transient failures (network, substituter); do not retry
  deterministic eval failures.
- Retention: keep the last N scans per flake (default 20) plus the latest
  successful scan; delete artifacts oldest-first.
- Diffing: compare the newest scan to the previous successful one using SARIF
  fingerprints (or `vulnxscan-diff`), so the UI can show
  `new`, `persisting`, `resolved`.

---

## 8. Exposure hints

The closure already tells us a vulnerable package is present at runtime. Since
we only scan NixOS configurations, we can add a small, documented layer of
hints by evaluating selected options from the same configuration:

- service enabled (`systemd.services.<name>.enable` / `services.*.enable`),
- listening ports (`config.networking.firewall.allowedTCPPorts`,
  `systemd.sockets`, service ports),
- whether a vulnerable package is the service's main package.

Implementation: a single `nix eval --json` expression returning a compact
attribute set, then a rule table mapping package/product → service/option
patterns. Hints are labelled as hints (`present`, `enabled`, `exposed`) and
never presented as proof of exploitability. Unmatched packages stay `present`.

---

## 9. Web panel

Navigation (left fold-out):

- **Overview** – totals, severity distribution, recent scans.
- **Flakes** – per-flake summary cards.
- **Add flake** – visible to allowed groups only.
- **Configure** – visible to allowed groups only; intervals, anonymous mode,
  allowed groups display, retention, whitelist import/export.
- **Account** – login/logout; when anonymous mode is on and the visitor is not
  logged in, only Overview and Flakes are shown.

Per-flake page:

- Top bar: flake URL, hosts scanned, last scan time, **Re-scan now**, **Remove**.
- Numbered overview: hosts scanned, open findings, median severity, highest
  severity, KEV/EPSS badges if present.
- Findings grouped per host, one section per `nixosConfigurations.<host>` with
  its own counts and median/max severity. Each row: severity, affected program
  (`package` + `version`), scanner agreement, exposure hint. Each row folds out
  to show references, fix state, fixed versions, patch evidence, mitigation
  text, and a **Dismiss** action (with comment and optional expiry).
- Scan history (including the host) with new/persisting/resolved counts.

Auth and roles:

- PAM login (`pam-client`) against the configured PAM service, server-side
  session, CSRF token, login throttling, secure cookie option.
- `allowedGroups` (default `["wheel"]`) gates add/configure/dismiss. Any
  authenticated user in those groups may act; there is no per-user ownership.
- Anonymous mode is a single global setting, default from the NixOS module and
  toggled by an administrator in Configure.

---

## 10. NixOS module

```nix
services.nix-cve = {
  enable = true;
  package = inputs.nix-cve.packages.${system}.default;
  listenAddress = "127.0.0.1";
  port = 8788;
  openFirewall = false;
  allowRemote = false;
  allowedGroups = [ "wheel" ];
  pamService = "nix-cve";
  anonymousView = false;        # admin can toggle in the panel
  stateDir = "/var/lib/nix-cve";
  scanInterval = "6h";
  maxConcurrentScans = 1;
  retentionScans = 20;
};
```

The module:

- asserts `nix.settings.experimental-features` includes `nix-command flakes`;
- creates the `nix-cve` user/group and `StateDirectory=nix-cve`;
- defines `security.pam.services.nix-cve` including `system-auth` (mirroring
  `nix-web-gui`);
- runs `nix-cve.service` (web) and `nix-cve-worker.service` (scans) with
  hardening, `Restart=on-failure`, and journald logging;
- exposes `environment.systemPackages = [ cfg.package ]` optionally;
- opens the firewall port only when `openFirewall && !loopback`;
- asserts `allowRemote` requires a non-empty `allowedGroups` and a TLS reverse
  proxy in front.

Ojuny integration: add the flake input and
`services.nix-cve.enable = true;` to `ojuny-home-server-template`, optionally
behind `ojuny.security.nix-cve.enable`.

---

## 11. Milestones

### M0 – Foundation

- Rust workspace, `flake.nix` dev shell, CI, sqlx migrations, config.
- Pin `nixpkgs`, `sbomnix`, `vulnix`, `grype`.
- Exit: `nix build`, `cargo test`, and a hello-world axum route pass.

### M1 – Scan engine CLI

- `nix-cve scan <url>`: validate URL, lock, discover every host, eval each
  offline, run `vulnxscan`, and store artifacts per host.
- URL validation unit tests; CSV/SARIF/evidence parsers with fixtures.
- Exit: scanning two known public flakes produces stable findings and no
  network access during evaluation (verified by a test unit with
  `PrivateNetwork=yes`).

### M2 – Worker, DB and diffs

- SQLite schema, worker loop, leases, retries, retention, scan diffing.
- Whitelist CSV export from `dismissal`.
- Exit: repeated scans of the same flake are incremental, and a second scan
  correctly reports new/persisting/resolved.

### M3 – Web panel and PAM

- axum server, PAM login, sessions, CSRF, roles, anonymous mode.
- Overview, flake list, add/remove, re-scan, findings fold-out, dismiss.
- Exit: NixOS VM test with two PAM users (allowed and denied), anonymous
  toggle, and a full add → scan → dismiss flow using a stub scanner.

### M4 – NixOS module and ojuny integration

- `services.nix-cve` with the options above; VM test for service startup,
  PAM, state dir and worker.
- Add to `ojuny-home-server-template` behind a flag.
- Exit: `nixos-rebuild switch` on a VM installs the panel; `wheel` user can add
  a flake; anonymous visitor can only view.

### M5 – Optional mitigation assistance

- From `fix_state`/`fix_versions`, generate a suggested overlay/version bump or
  service disable/port restriction, shown as a diff.
- One-click copies the snippet or opens a PR; never applies to the system.
- Exit: suggestions render for findings with known fixed versions and are
  clearly marked as suggestions.

---

## 12. Testing

- Unit: URL validation, CSV/SARIF/evidence parsing (fixtures committed),
  whitelist export, severity aggregation.
- Integration: one small public test flake per scan; snapshot the normalized
  findings, not raw tool output.
- Security: eval runs with no network and no secrets; a hostile eval fixture
  cannot write outside the state dir or reach the web process.
- NixOS VM: PAM allow/deny, anonymous mode, worker scan with a stub scanner,
  module options.
- CI: `nix flake check`, `cargo test`, `cargo clippy -D warnings`, `nixfmt`.

---

## 13. Risks and mitigations

| Risk | Mitigation |
|---|---|
| Untrusted flake evaluation | Dedicated user, offline eval, no IFD, systemd hardening, timeouts, no secrets. |
| Upstream tool output changes | Pin in `flake.lock`; parse structured formats with fixtures; adapter module per tool. |
| False positives (vulnix/OSV heuristics) | Whitelist/dismissals with comments and expiry; show scanner agreement; link to nix-security-tracker. |
| Expensive builds | One concurrent scan, cache by store path, gc roots, optional `--buildtime` preview. |
| Store growth | Retention plus `nix-cleaner` integration. |
| Public URL abuse / SSRF | Allowlist schemes, let Nix do fetching, no arbitrary HTTP from the app. |
| License compatibility | We only invoke upstream tools as subprocesses; ojuny code stays GPL-3.0. |

---

## 14. Decisions (resolved)

- **Stack:** Rust + axum + tokio + SQLite + Askama/Maud + HTMX.
- **Scanner:** `vulnxscan` (sbomnix) with Grype, OSV and Vulnix.
- **Closure:** runtime closure only; `--buildtime` is a future preview option.
- **Import-from-derivation:** disabled by default during offline evaluation.
  When Nix reports that evaluation requires IFD, the evaluation is retried once
  with IFD enabled (still offline). `--allow-ifd` forces it from the start.
- **UI:** server-rendered with HTMX; Svelte only if ojuny wants shared
  components later.
- **Theming:** built-in Nord palette served at `/theme.css`; with stylix the
  NixOS module generates the palette from `config.lib.stylix.colors`, and
  `services.nix-cve.theme.palette` / `theme.extraCss` override it.
- **Findings UI:** grouped by package per host (median severity, all issues in
  the fold-out), with the scanner's CVE description and the `nix why-depends`
  chain that pulls the package into the closure.
- **Auth:** PAM with `allowedGroups` (wheel default), server-wide flake list,
  global anonymous read-only toggle.
- **Targets:** public flakes, `nixosConfigurations` only.
- **Mitigation:** suggest, never auto-apply.
