# nix-cve

A web panel that scans the NixOS configurations of registered public flakes for
vulnerabilities and shows the results per flake. It is built around
`vulnxscan`/`sbomnix`, Grype, OSV and Vulnix: register a public flake by git URL,
and the panel evaluates every `nixosConfigurations.<host>` output it exposes,
runs the scan engine over each runtime closure, and indexes the findings
(severity, affected package, CVE description, fix state, dependency chain) so
they can be reviewed per host, diffed across scans and dismissed with a comment.

A registered flake is scanned for every `nixosConfigurations.<host>` it
exposes; there is no separate host to choose when adding it. The sidebar lists
each registered flake directly, and its detail page groups findings per host.

## Status

**M0 – M5 are complete** (foundation, the scan engine CLI, the worker with
persistence and diffing, the web panel with PAM authentication, the NixOS
module with ojuny integration, and advisory mitigation suggestions). See
[PLAN.md](PLAN.md) for the roadmap.

## Quick start

Requires Nix with flakes enabled.

Try the panel locally:

```sh
nix run .
# -> http://127.0.0.1:8788/  (no login, throwaway database, worker enabled)
```

This demo mode disables authentication, uses an ephemeral state directory under
`$TMPDIR`, and removes it on exit. It always binds to loopback; `--no-auth` is
rejected on a non-loopback address. Add a public flake URL in the panel and the
in-process worker scans it.

Enter a shell with the CLI on `PATH`:

```sh
nix shell .
nix-cve scan github:owner/repo
nix-cve serve                 # real panel: PAM auth, persistent state
nix-cve worker                # separate scan worker
```

`nix-cve serve` expects the PAM service (`--pam-service`, default `nix-cve`) to
exist; the NixOS module installs it. For an explicit local demo outside
`nix run`, pass `nix-cve serve --no-auth --ephemeral`.

For development, use the dev shell (Rust toolchain plus the scanning tools):

```sh
nix develop      # enter the dev shell with the pinned toolchain
cargo test       # run the workspace tests
nix build .#unwrapped   # build the package
```

## Findings

Scanner output is translated into plain-language labels in the panel: fix and
patch states read as "Fix available", "No fix available" or "Patch naming this
CVE present on all components", for example. In particular,
`no_component_match` means there is no patch-name evidence for the finding; it
does not mean the package is unpatched. Missing descriptions and CVSS scores can
be filled in from OSV, and from NVD when `NVD_API_KEY` is set.

## Theme

The panel ships a Nord palette (base16) and serves it at `/theme.css`. When
[stylix](https://github.com/nix-community/stylix) is enabled, the NixOS module
generates that stylesheet from the host's stylix colours, so the panel follows
the system theme. Override individual colours with
`services.nix-cve.theme.palette` or append CSS with `theme.extraCss`.

## Worker

`nix-cve worker` runs the scan loop (scheduling, scanning, persistence and
scan-to-scan diffing). `nix-cve admin export-whitelist --flake-id N` exports the
dismissals for a flake as a whitelist CSV.

## Repository layout

| Path | Purpose |
|---|---|
| `crates/nix-cve-core` | Core library: domain types, config, scan/parse logic. |
| `crates/nix-cve-db` | SQLite access and sqlx migrations wiring. |
| `crates/nix-cve-cli` | Binary: `serve`, `worker`, `scan` and `admin` commands. |
| `migrations` | sqlx SQL migrations for the SQLite schema. |
| `PLAN.md` | Full design document: architecture, data model, milestones. |

## Documentation

- [PLAN.md](PLAN.md) – the full design and milestones.
- [docs/ojuny-integration.md](docs/ojuny-integration.md) – deploying nix-cve on
  an ojuny home server.
- [docs/mitigations.md](docs/mitigations.md) – how mitigation suggestions are
  derived and what they mean.
- [DRAFT.md](DRAFT.md) – earlier outline (superseded by PLAN.md).

## License

GPL-3.0-or-later. See [LICENSE](LICENSE).
