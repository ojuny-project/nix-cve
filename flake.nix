{
  description = "Web panel that scans the NixOS configurations of public flakes for vulnerabilities";

  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";

  outputs =
    { self, nixpkgs }:
    let
      systems = [
        "x86_64-linux"
        "aarch64-linux"
      ];
      forAllSystems = nixpkgs.lib.genAttrs systems;
      pkgsFor = system: nixpkgs.legacyPackages.${system};
    in
    {
      devShells = forAllSystems (system: {
        default = (pkgsFor system).mkShell {
          packages = with pkgsFor system; [
            rustc
            cargo
            clippy
            rustfmt
            sqlx-cli
            nix
            git
            pkg-config
            openssl
            sqlite
            pam
            jq
            sbomnix
            grype
            vulnix
            rustPlatform.bindgenHook
          ];
        };
      });

      formatter = forAllSystems (system: (pkgsFor system).nixfmt);

      packages = forAllSystems (
        system:
        let
          pkgs = pkgsFor system;
          unwrapped = pkgs.rustPlatform.buildRustPackage {
            pname = "nix-cve";
            version = "0.1.0";
            src = ./.;
            cargoLock.lockFile = ./Cargo.lock;
            nativeBuildInputs = [
              pkgs.pkg-config
              pkgs.rustPlatform.bindgenHook
            ];
            buildInputs = [
              pkgs.sqlite
              pkgs.pam
            ];
            meta.mainProgram = "nix-cve";
          };
        in
        {
          inherit unwrapped;

          default = pkgs.symlinkJoin {
            name = "nix-cve";
            paths = [ unwrapped ];
            nativeBuildInputs = [ pkgs.makeWrapper ];
            postBuild = ''
              wrapProgram $out/bin/nix-cve \
                --prefix PATH : ${
                  pkgs.lib.makeBinPath [
                    pkgs.nix
                    pkgs.sbomnix
                    pkgs.grype
                    pkgs.vulnix
                    pkgs.git
                  ]
                } \
                --set SSL_CERT_FILE ${pkgs.cacert}/etc/ssl/certs/ca-bundle.crt
            '';
          };
        }
      );

      apps = forAllSystems (system: {
        default = {
          type = "app";
          program = "${self.packages.${system}.default}/bin/nix-cve";
        };
      });

      nixosModules.default = import ./nix/module.nix { inherit self; };

      checks = forAllSystems (system: {
        nixos-test = (pkgsFor system).testers.nixosTest (
          import ./nix/tests/default.nix { inherit self system; }
        );
        worker-test = (pkgsFor system).testers.nixosTest (
          import ./nix/tests/worker.nix { inherit self system; }
        );
      });
    };
}
