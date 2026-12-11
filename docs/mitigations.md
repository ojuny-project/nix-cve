# Mitigation suggestions

## Purpose

For each finding, nix-cve derives suggested actions and shows them in the
finding fold-out next to the evidence: text plus an optional snippet (an overlay,
a firewall change) that the user can copy. Nothing is applied to any system.

## Inputs

Suggestions use data already recorded for a finding:

- **CVE id** (`vuln_id`) and reference URL.
- **Package** and **version** in the scanned closure.
- **Fix state** (`fix_state`): `fixed`, `not-fixed`, `wont-fix`, `unknown`.
- **Fixed versions** (`fix_versions`): versions that resolve the issue.
- **Patch state** (`patch_state`): downstream patch already present (SARIF/evidence).

Inputs come from `vulns.csv`, `vulns.sarif` (fix data) and `evidence.json`
(patch evidence). Missing fields just make suggestions less specific.

## Priority rules

Rules are evaluated in order; the first matching rule wins.

1. **Patch already applied** (`patch_state` indicates the fix is present) →
   no action. Show "already patched in this build" and stop.
2. **Fixed versions available** → recommend the smallest safe change:
   - upgrade nixpkgs (preferred), then rebuild;
   - if that is not possible, override or backport the package.
3. **`wont-fix` / `not-fixed`** → no upstream fix is expected, so suggest
   exposure reduction instead.
4. **Otherwise** (unknown fix state, no version data) → manual review: read the
   advisory, check reachability, and dismiss or escalate.

## Exposure reduction

When no fix exists, suggestions aim to reduce exposure. All are **low
confidence** and require human judgement:

- restrict network exposure (firewall ports, bind to loopback);
- disable the service if it is not needed;
- remove the package if nothing depends on it.

These are guesses from the package and exposure hints, not proof that a service
is reachable or exploitable.

## Confidence levels

- **High** – a fixed version is known and maps cleanly to the package; the
  suggested upgrade is likely to resolve the finding.
- **Medium** – a fix exists but may need a backport or a manual override.
- **Low** – exposure-reduction ideas or anything from incomplete data; treat as
  a starting point only.

## Hard policy

- nix-cve **suggests only**; it never edits a flake, rebuilds, or applies a
  change to a running system.
- Applying a mitigation is a human action: edit the flake, run
  `nixos-rebuild switch`, and re-scan to confirm.

## False positives

A finding means a vulnerable package is **present in the closure**, not that it
is reachable or exploitable. If a finding is a false positive, dismiss it in the
UI with a comment (and optional expiry). Dismissals are exported as the
vulnxscan whitelist, so the next scan no longer reports it.

## Worked example

Finding: `CVE-2024-XXXX` in `openssl 3.0.14`, `fix_state = fixed`,
`fix_versions = 3.0.15`, `patch_state = unpatched`. Rule 2 applies.

- Suggestion (high confidence): upgrade nixpkgs so `openssl` resolves to
  `>= 3.0.15`, then rebuild and re-scan.
- Fallback snippet: an overlay pinning `openssl` to the fixed version, when the
  pinned nixpkgs cannot be bumped yet.
- After the rebuild, a re-scan should show the finding as `resolved`.
