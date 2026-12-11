{ self, ... }:
{
  name = "nix-cve-worker";

  nodes.server =
    { pkgs, ... }:
    {
      imports = [ self.nixosModules.default ];

      services.nix-cve = {
        enable = true;
        worker.enable = true;
        listenAddress = "127.0.0.1";
        port = 8788;
        allowedGroups = [ "wheel" ];
        scanInterval = 60;
      };

      nix.settings.experimental-features = [
        "nix-command"
        "flakes"
      ];
      networking.hostName = "server";
      environment.systemPackages = [ pkgs.sqlite ];
    };

  testScript = ''
    import time

    start_all()
    server.wait_for_unit("nix-cve-worker.service")

    active = server.succeed("systemctl is-active nix-cve-worker.service").strip()
    assert active == "active", "worker is not active: " + active

    server.succeed("test -f /var/lib/nix-cve/nix-cve.db")

    tables = server.succeed(
        "sqlite3 /var/lib/nix-cve/nix-cve.db \"SELECT count(*) FROM sqlite_master WHERE type='table' AND name IN ('flake','scan','finding','session','job_lease');\""
    ).strip()
    assert tables == "5", "expected 5 schema tables, got " + tables

    # Give the worker time to poll, then make sure the empty database stays idle.
    time.sleep(5)
    scans = server.succeed(
        "sqlite3 /var/lib/nix-cve/nix-cve.db 'SELECT count(*) FROM scan;'"
    ).strip()
    assert scans == "0", "expected no scans, got " + scans

    server.stop_job("nix-cve-worker.service")
    server.wait_until_succeeds("! systemctl is-active --quiet nix-cve-worker.service")
  '';
}
