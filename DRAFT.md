# goal

a web panel with a left side fold-out list menu, which contains an overview at the top, then a list of flakes, and at the bottom an "add flake" listing, a "configure" listing and an account listing (or log in if set up with anonymous view, which has no add flake or configure)

# functionality

## stage 1

- obtain and agregate CVE data
- create indexed, searchable database
- pre-link database to nix package names
- create timed job for this with configurable timer

# stage 2

- create flake database
- flake add/remove functionality
- pull closure for a flake
- extract full list of potential CVE targets from flake, generate list.
- create timed job for doing this for each flake and caching CVE targets list, configurable timer

# stage 3

- for each flake, create a duplicate of the CVE database, filtered to CVEs matching the potential CVE targets list
- for each remaining CVE, check affected versions against installed version in the flake, filter using that
- for each remaining CVE, check if the flake as a whole contains the configuration that causes the vulnerability, mark using that
- create timed job for doing this with configurable timer

# stage 4

- create web panel
- PAM auth (see nix-web-gui)
- hook up add flake functionality
- create per-flake page with a top bar that allows running a re-scan immediately as well as removing the flake
- main panel provides a numbered overview of open CVEs on this flake alongside a median severity and highest severity score
- below scores, a list of CVE's open on this flake, each CVE must list its severity, affected program, whether the configuration carries the vulnerability, and a button to fold out the entry.
- fold-out should contain mitigation.

# stage 5

- optional
- somehow figure out if it's possible to automatically generate suggested mitigations and allow one-button application of these mitigations. 


