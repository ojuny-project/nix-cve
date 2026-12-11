# ojuny integration

`nix-cve` is an optional service for ojuny home servers. It scans the NixOS
configurations of public flakes and serves a web panel for reviewing the
results. You can point it at any public flake, including the ojuny home
server's own flake URL.

This repository does not modify ojuny. You add the input to your own home
server flake.

## Adding it to an ojuny home server flake

Add the flake input:

```nix
inputs.nix-cve.url = "github:deniswernert/nix-cve"; # replace with the real repo URL
```

Then include the module in your `modules` list:

```nix
inputs.nix-cve.nixosModules.default
```

Example configuration:

```nix
services.nix-cve = {
  enable = true;
  listenAddress = "127.0.0.1";
  port = 8788;
  allowedGroups = [ "wheel" ];
  anonymousView = false;
  worker.enable = true;
  scanInterval = 21600;   # seconds, 6 hours
  retentionScans = 20;
};
```

The module defaults to listening on loopback. Set `allowRemote = true` only
when you put a TLS reverse proxy in front of the panel.

## Access

The panel is meant to sit behind a TLS reverse proxy when exposed beyond the
host. Anonymous read-only mode is toggled by an administrator in **Configure**;
when it is on, unauthenticated visitors see only the overview and flake list.

## Authentication

Login uses PAM against the server's device accounts, gated by
`allowedGroups` (`wheel` by default). The web service runs as `root` so PAM can
read the system account database, the same approach as `nix-web-gui`. The
worker runs as the dedicated `nix-cve` user.

## Adding flakes

Users in an allowed group add a public flake git URL. Every
`nixosConfigurations.<host>` it exposes is scanned automatically; there is no
host to pick. The worker scans each flake on the configured interval and
records the results per host in the panel.

## Theming

The panel has a built-in Nord palette. With stylix enabled on the host, the
module generates `/etc/nix-cve/theme.css` from `config.lib.stylix.colors`, so
the panel matches the rest of the system. For a custom look, set
`services.nix-cve.theme.palette` (a set of hex colours) or append CSS with
`theme.extraCss`.

## Data enrichment

Scan findings are enriched from OSV automatically. To also use NVD, set the
optional `NVD_API_KEY` environment variable for the worker; without it, NVD is
skipped. Enrichment fills in missing vulnerability descriptions and CVSS scores,
so the panel can show readable text and severity values even when a scanner
reported neither. Results are cached for 7 days, so repeated scans do not
re-query the upstream services.

## State

The SQLite database and scan artifacts live in `services.nix-cve.stateDir`
(default `/var/lib/nix-cve`). Keep this directory on persistent storage.

## What is scanned

Only public flakes, and only their `nixosConfigurations` outputs. The target
flake is fetched and evaluated, never modified.

## Caveats

Findings are closure-based: they show that a vulnerable package is present in
the runtime closure, not that it is reachable. Heuristic CPE/OSV matching
produces false positives; dismiss them in the UI with a comment. Dismissals are
exported as a vulnxscan whitelist.

## Trying ojuny-template

`ojuny-template` is a good first target:

```sh
nix run . -- scan github:ojuny-project/ojuny-template
```

Both `fixture` and `ojuny` are discovered and scanned automatically. This flake
generates stylix assets at evaluation time, so the first evaluation reports that
import-from-derivation is disabled; nix-cve retries that evaluation with IFD
enabled automatically. Evaluation always stays offline. `--allow-ifd` is
available as an explicit override.
