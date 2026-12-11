# nix-cve

A web panel that scans the NixOS configurations of registered public flakes for
vulnerabilities and shows the results per flake. It is built around
`vulnxscan`/`sbomnix`, Grype, OSV and Vulnix: register a public flake by git URL,
and the panel evaluates only its `nixosConfigurations` outputs, runs the scan
engine over the runtime closure, and indexes the findings (severity,
affected package, fix state, exposure hints) so they can be reviewed, diffed
across scans and dismissed with a comment.

## Status

**M0 – M5 are complete** (foundation, the scan engine CLI, the worker with
persistence and diffing, the web panel with PAM authentication, the NixOS
module with ojuny integration, and advisory mitigation suggestions). See
[PLAN.md](PLAN.md) for the roadmap.

## Quick start

Requires Nix with flakes enabled.

Run the tool directly:

```sh
nix run . -- scan github:owner/repo --host myhost
```

Or enter a shell with `nix-cve` on `PATH`:

```sh
nix shell .
nix-cve scan github:owner/repo --host myhost
```

For development, use the dev shell (Rust toolchain plus the scanning tools):

```sh
nix develop      # enter the dev shell with the pinned toolchain
cargo test       # run the workspace tests
nix build .#unwrapped   # build the package
```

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
