{ self }:
{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.services.nix-cve;
  inherit (lib)
    mkEnableOption
    mkIf
    mkOption
    types
    ;

  system = pkgs.stdenv.hostPlatform.system;

  isLoopback =
    address:
    builtins.elem address [
      "127.0.0.1"
      "::1"
      "localhost"
    ];

  experimentalFeatures = config.nix.settings.experimental-features or [ ];
  hasExperimentalFeature = name: lib.any (feature: lib.hasInfix name feature) experimentalFeatures;

  stateDir = cfg.stateDir;

  # Read the host's stylix palette when stylix is in use.
  stylixColors = if (config.stylix.enable or false) then (config.lib.stylix.colors or { }) else { };

  # Explicit palette overrides stylix; falls back to stylix, then the built-in
  # Nord palette compiled into nix-cve.
  palette =
    if cfg.theme.palette != { } then
      cfg.theme.palette
    else if stylixColors != { } then
      {
        bg = stylixColors.base00;
        panel = stylixColors.base01;
        border = stylixColors.base02;
        muted = stylixColors.base04;
        text = stylixColors.base05;
        accent = stylixColors.base0D;
        accent-text = stylixColors.base00;
        error = stylixColors.base08;
      }
    else
      { };

  hex =
    value:
    let
      stripped = lib.removePrefix "#" value;
    in
    "#${stripped}";

  themeCss =
    if palette == { } then
      cfg.theme.extraCss
    else
      ''
        :root {
        ${lib.concatStrings (lib.mapAttrsToList (name: value: "  --${name}: ${hex value};\n") palette)}}
        ${cfg.theme.extraCss}
      '';

  commonEnv = {
    NIX_CVE_STATE_DIR = stateDir;
    NIX_CVE_DATABASE_URL = "sqlite://${stateDir}/nix-cve.db?mode=rwc";
    NIX_CVE_LISTEN = "${cfg.listenAddress}:${toString cfg.port}";
    NIX_CVE_ALLOWED_GROUPS = lib.concatStringsSep "," cfg.allowedGroups;
    NIX_CVE_ANONYMOUS_VIEW = lib.boolToString cfg.anonymousView;
    NIX_CVE_SCAN_INTERVAL_SECS = toString cfg.scanInterval;
    NIX_CVE_MAX_CONCURRENT_SCANS = toString cfg.maxConcurrentScans;
    NIX_CVE_THEME_CSS = "/etc/nix-cve/theme.css";
  };
in
{
  options.services.nix-cve = {
    enable = mkEnableOption "the nix-cve web panel";

    package = mkOption {
      type = types.package;
      default = self.packages.${system}.default;
      defaultText = lib.literalMD "`nix-cve` from this flake";
      description = "The nix-cve package to use.";
    };

    listenAddress = mkOption {
      type = types.str;
      default = "127.0.0.1";
      description = "Address the web panel listens on.";
    };

    port = mkOption {
      type = types.port;
      default = 8788;
      description = "Port the web panel listens on.";
    };

    openFirewall = mkOption {
      type = types.bool;
      default = false;
      description = "Open the web panel port in the firewall.";
    };

    allowRemote = mkOption {
      type = types.bool;
      default = false;
      description = ''
        Allow the web panel to listen on a non-loopback address. This should
        only be used behind a TLS reverse proxy.
      '';
    };

    allowedGroups = mkOption {
      type = types.listOf types.str;
      default = [ "wheel" ];
      description = "Groups allowed to add and configure flakes.";
    };

    pamService = mkOption {
      type = types.str;
      default = "nix-cve";
      description = "PAM service used to authenticate users.";
    };

    anonymousView = mkOption {
      type = types.bool;
      default = false;
      description = "Allow unauthenticated read-only access. Administrators can toggle this in the panel.";
    };

    stateDir = mkOption {
      type = types.str;
      default = "/var/lib/nix-cve";
      description = "Directory for the database and scan artifacts.";
    };

    scanInterval = mkOption {
      type = types.ints.positive;
      default = 21600;
      description = "Default scan interval in seconds.";
    };

    maxConcurrentScans = mkOption {
      type = types.ints.positive;
      default = 1;
      description = "Maximum number of concurrent scans.";
    };

    retentionScans = mkOption {
      type = types.ints.positive;
      default = 20;
      description = "Number of scans to keep per flake.";
    };

    secureCookie = mkOption {
      type = types.bool;
      default = false;
      description = "Mark session cookies as secure. Enable this when serving over HTTPS.";
    };

    theme = {
      palette = mkOption {
        type = types.attrsOf types.str;
        default = { };
        example = {
          bg = "2e3440";
          panel = "3b4252";
          text = "e5e9f0";
          muted = "d8dee9";
          border = "434c5e";
          accent = "81a1c1";
          accent-text = "2e3440";
          error = "bf616a";
        };
        description = ''
          Explicit colour palette for the panel. Keys become the CSS custom
          properties `--<key>`; values are hex colours with or without `#`.

          When empty, the host's stylix colours are used if stylix is enabled,
          otherwise the built-in Nord palette compiled into nix-cve.
        '';
      };

      extraCss = mkOption {
        type = types.lines;
        default = "";
        description = "Extra CSS appended to the generated theme stylesheet.";
      };
    };

    cli.enable = mkOption {
      type = types.bool;
      default = true;
      description = "Add the nix-cve CLI to the system path.";
    };

    worker.enable = mkOption {
      type = types.bool;
      default = true;
      description = "Run the scan worker.";
    };

    worker.user = mkOption {
      type = types.str;
      default = "nix-cve";
      description = "User the scan worker runs as.";
    };
  };

  config = mkIf cfg.enable {
    assertions = [
      {
        assertion = isLoopback cfg.listenAddress || (cfg.allowRemote && cfg.allowedGroups != [ ]);
        message = ''
          services.nix-cve: listenAddress must be a loopback address, or
          allowRemote must be enabled together with a non-empty allowedGroups.
        '';
      }
      {
        assertion = hasExperimentalFeature "nix-command" && hasExperimentalFeature "flakes";
        message = ''
          services.nix-cve requires nix.settings.experimental-features to
          include "nix-command" and "flakes".
        '';
      }
    ];

    users.groups.nix-cve = { };

    users.users.nix-cve = {
      isSystemUser = true;
      group = "nix-cve";
      home = stateDir;
    };

    # The web panel runs as root (PAM) while the worker runs as nix-cve, so the
    # shared SQLite database and its WAL files must be group-writable.
    systemd.tmpfiles.rules = [
      "d ${stateDir} 2770 nix-cve nix-cve -"
    ];

    systemd.services.nix-cve-migrate = {
      description = "nix-cve database migration";
      wantedBy = [ "multi-user.target" ];
      before = [ "nix-cve.service" ];
      environment = commonEnv;
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
        ExecStart = "${cfg.package}/bin/nix-cve admin migrate";
        User = "nix-cve";
        Group = "nix-cve";
        UMask = "0007";
        ProtectSystem = "strict";
        ReadWritePaths = [ stateDir ];
        PrivateTmp = true;
      };
    };

    security.pam.services.system-auth = { };

    environment.etc."nix-cve/theme.css".text = themeCss;

    security.pam.services.${cfg.pamService}.text = ''
      auth include system-auth
      account include system-auth
      password include system-auth
      session include system-auth
    '';

    systemd.services.nix-cve = {
      description = "nix-cve web panel";
      wantedBy = [ "multi-user.target" ];
      wants = [ "network.target" ];
      requires = [ "nix-cve-migrate.service" ];
      after = [
        "network.target"
        "nix-cve-migrate.service"
      ];
      environment = commonEnv;
      serviceConfig = {
        ExecStart = "${cfg.package}/bin/nix-cve serve";
        # PAM needs access to the system account database.
        User = "root";
        Group = "nix-cve";
        UMask = "0007";
        Restart = "on-failure";
        RestartSec = "2s";
        ProtectSystem = "strict";
        ReadWritePaths = [ stateDir ];
        PrivateTmp = true;
        ProtectHome = "read-only";
        NoNewPrivileges = false;
      };
    };

    systemd.services.nix-cve-worker = mkIf cfg.worker.enable {
      description = "nix-cve scan worker";
      wantedBy = [ "multi-user.target" ];
      wants = [ "network.target" ];
      requires = [ "nix-cve-migrate.service" ];
      after = [
        "network.target"
        "nix-cve-migrate.service"
      ];
      environment = commonEnv;
      serviceConfig = {
        ExecStart = "${cfg.package}/bin/nix-cve worker";
        User = cfg.worker.user;
        Group = "nix-cve";
        UMask = "0007";
        Restart = "on-failure";
        RestartSec = "2s";
        ProtectSystem = "strict";
        ReadWritePaths = [ stateDir ];
        PrivateTmp = true;
      };
    };

    networking.firewall.allowedTCPPorts = mkIf (cfg.openFirewall && cfg.listenAddress != "127.0.0.1") [
      cfg.port
    ];

    environment.systemPackages = mkIf cfg.cli.enable [ cfg.package ];
  };
}
