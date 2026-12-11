{ self, ... }:
{
  name = "nix-cve";

  nodes.server =
    { pkgs, ... }:
    {
      imports = [ self.nixosModules.default ];

      services.nix-cve = {
        enable = true;
        worker.enable = false;
        listenAddress = "127.0.0.1";
        port = 8788;
        allowedGroups = [ "wheel" ];
      };

      users.mutableUsers = false;
      users.users.alice = {
        isNormalUser = true;
        extraGroups = [ "wheel" ];
        password = "alice";
      };
      users.users.bob = {
        isNormalUser = true;
        password = "bob";
      };

      nix.settings.experimental-features = [
        "nix-command"
        "flakes"
      ];
      networking.hostName = "server";
      environment.systemPackages = [ pkgs.curl ];
    };

  testScript = ''
    import re

    BASE = "http://127.0.0.1:8788"

    def login(user, jar):
        server.succeed(
            "curl -s -o /dev/null -c " + jar
            + " -d 'username=" + user + "&password=" + user + "' "
            + BASE + "/login"
        )

    def csrf(path, jar, required=True):
        page = server.succeed("curl -s -b " + jar + " " + BASE + path)
        match = re.search(r'name="csrf" value="([^"]+)"', page)
        if required:
            assert match, "csrf token not found on " + path
        return match.group(1) if match else ""

    def post(path, jar, data):
        return server.succeed(
            "curl -s -o /dev/null -w '%{http_code}' -b " + jar
            + " -d '" + data + "' " + BASE + path
        ).strip()

    start_all()
    server.wait_for_unit("nix-cve.service")
    server.wait_for_open_port(8788)

    # alice is in wheel and may add a flake.
    login("alice", "/tmp/alice.jar")
    alice_token = csrf("/flakes/new", "/tmp/alice.jar")
    alice_data = (
        "csrf=" + alice_token
        + "&url=github%3Aojuny-project%2Fojuny-template&host=fixture"
    )
    alice_status = post("/flakes", "/tmp/alice.jar", alice_data)
    assert alice_status == "303", "alice add flake: " + alice_status

    # bob is not in wheel and must be denied.
    login("bob", "/tmp/bob.jar")
    bob_token = csrf("/", "/tmp/bob.jar", required=False)
    bob_data = (
        "csrf=" + bob_token
        + "&url=github%3Aojuny-project%2Fojuny-template&host=fixture"
    )
    bob_status = post("/flakes", "/tmp/bob.jar", bob_data)
    assert bob_status == "403", "bob add flake: " + bob_status

    # alice enables anonymous view.
    settings_token = csrf("/settings", "/tmp/alice.jar")
    settings_data = (
        "csrf=" + settings_token
        + "&anonymous_view=on"
        + "&scan_interval=21600"
        + "&max_concurrent_scans=1"
        + "&retention_scans=20"
    )
    settings_status = post("/settings", "/tmp/alice.jar", settings_data)
    assert settings_status == "303", "settings: " + settings_status

    # Without a cookie the panel is readable but not writable.
    anonymous_home = server.succeed(
        "curl -s -o /dev/null -w '%{http_code}' " + BASE + "/"
    ).strip()
    assert anonymous_home == "200", "anonymous home: " + anonymous_home

    anonymous_add = server.succeed(
        "curl -s -o /dev/null -w '%{http_code}' " + BASE + "/flakes/new"
    ).strip()
    assert anonymous_add in ("303", "403"), "anonymous add: " + anonymous_add
  '';
}
