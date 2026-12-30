{
  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
    nix-github-actions.url = "github:nix-community/nix-github-actions";
    nix-github-actions.inputs.nixpkgs.follows = "nixpkgs";
  };

  outputs =
    {
      self,
      nixpkgs,
      nix-github-actions,
      ...
    }:
    let
      systems = [
        "aarch64-linux"
        "x86_64-linux"
      ];

      forEachSystem = nixpkgs.lib.genAttrs systems;

      pkgsFor =
        system:
        import nixpkgs {
          inherit system;
          overlays = [ self.overlays.default ];
        };
    in
    {
      # Each top-level entry in modules/ is a module, either a .nix file or a
      # directory with a default.nix. Directories can hold data files alongside.
      nixosModules.default =
        let
          modulePath = ./modules;
        in
        map (name: modulePath + "/${name}") (builtins.attrNames (builtins.readDir modulePath));

      overlays.default = final: prev: {
        ubootRenegade = final.callPackage ./pkgs/uboot-renegade.nix { };
        chromiumGles2 = final.callPackage ./pkgs/chromium-gles2 { };
        homed = final.callPackage ./pkgs/homed.nix { };
        smcChargeLimit = final.callPackage ./pkgs/smc-charge-limit { };
        zhaquirkSnzb04pr2 = final.callPackage ./pkgs/zha-quirk-snzb04pr2.nix { };
        zhaquirkSnzb09p = final.callPackage ./pkgs/zha-quirk-snzb09p.nix { };
        zhaCustomQuirks = final.callPackage ./pkgs/zha-custom-quirks.nix { };
        zigbeeCo2Sensor = final.callPackage ./pkgs/zigbee-co2-sensor { };
        zigbeeCo2SensorConfig = final.callPackage ./pkgs/zigbee-co2-sensor/config.nix { };
        zhaquirkZigbeeCo2Sensor = final.callPackage ./pkgs/zigbee-co2-sensor/zha-quirk.nix { };
        tones = final.callPackage ./pkgs/tones.nix { };
        smartHouseYaml = final.callPackage ./pkgs/smart-house-yaml.nix { };
        reolink-cli = final.callPackage ./pkgs/reolink-cli.nix { };
        reolink-register = final.callPackage ./pkgs/reolink-register { };
      };

      legacyPackages = forEachSystem pkgsFor;

      devShells = forEachSystem (system: {
        default = (pkgsFor system).mkShell {
          packages = with (pkgsFor system); [
            cargo
            rustfmt
            clippy
            # This brings in rust source for rust-analyzer
            rustc
          ];
        };

        # ESPHome firmware, e.g. pkgs/zigbee-co2-sensor. Compiling nRF52 targets downloads the
        # nRF Connect SDK and Zephyr toolchain into ~/.cache, so builds happen
        # here rather than in a derivation.
        esphome = (pkgsFor system).mkShell {
          packages = with (pkgsFor system); [
            esphome
            # west clones the nRF Connect SDK with git
            git
          ];
        };
      });

      # `nix fmt`: nixfmt, rustfmt, and actionlint (with shellcheck for `run:`
      # steps). actionlint only checks, so findings fail `nix fmt -- --ci`.
      formatter = forEachSystem (
        system:
        let
          pkgs = pkgsFor system;
        in
        pkgs.nixfmt-tree.override {
          runtimeInputs = [
            pkgs.actionlint
            pkgs.shellcheck
            pkgs.rustfmt
          ];
          settings.formatter = {
            actionlint = {
              command = "actionlint";
              includes = [ ".github/workflows/*.yml" ];
            };
            # Edition comes from rustfmt.toml, which cargo fmt also reads
            rustfmt = {
              command = "rustfmt";
              includes = [ "*.rs" ];
            };
          };
        }
      );

      nixosConfigurations =
        let
          # Auto-import all modules. Each module must be behind an enable flag.
          nixosSystem =
            args:
            nixpkgs.lib.nixosSystem (
              args
              // {
                modules =
                  self.nixosModules.default
                  ++ (args.modules or [ ])
                  ++ [
                    { nixpkgs.overlays = [ self.overlays.default ]; }
                  ];
              }
            );
        in
        {
          homemac = nixosSystem {
            system = "x86_64-linux";
            modules = [
              ./configurations/homemac/configuration.nix
            ];
          };

          homestone = nixosSystem {
            system = "x86_64-linux";
            modules = [
              ./configurations/homestone/configuration.nix
            ];
          };

          homesurface = nixosSystem {
            system = "x86_64-linux";
            modules = [
              ./configurations/homesurface/configuration.nix
            ];
          };

          homepi = nixosSystem {
            system = "aarch64-linux";
            modules = [
              ./configurations/homepi/configuration.nix
            ];
          };

          homeroc = nixosSystem {
            system = "aarch64-linux";
            modules = [
              ./configurations/homeroc/configuration.nix
            ];
          };

          orbvm = nixosSystem {
            system = "aarch64-linux";
            modules = [
              ./configurations/orbvm/configuration.nix
            ];
          };
        };

      githubActions = nix-github-actions.lib.mkGithubMatrix {
        inherit (self) checks;
      };

      checks = {
        x86_64-linux = {
          devShell = self.devShells.x86_64-linux.default;
          esphomeDevShell = self.devShells.x86_64-linux.esphome;
          inherit (pkgsFor "x86_64-linux") zigbeeCo2Sensor zigbeeCo2SensorConfig;
          homemac = self.nixosConfigurations.homemac.config.system.build.toplevel;
          homestone = self.nixosConfigurations.homestone.config.system.build.toplevel;
          homesurface = self.nixosConfigurations.homesurface.config.system.build.toplevel;
        };
        aarch64-linux = {
          inherit (pkgsFor "aarch64-linux") homed zhaCustomQuirks;
          # ubootRenegade is broken in CI (Error 126 cross-compilation issue)
          # inherit (pkgsFor "aarch64-linux") ubootRenegade;
          devShell = self.devShells.aarch64-linux.default;
          esphomeDevShell = self.devShells.aarch64-linux.esphome;
          inherit (pkgsFor "aarch64-linux") zigbeeCo2Sensor zigbeeCo2SensorConfig;
          homepi = self.nixosConfigurations.homepi.config.system.build.toplevel;
          # homeroc = self.nixosConfigurations.homeroc.config.system.build.toplevel;
          orbvm = self.nixosConfigurations.orbvm.config.system.build.toplevel;
        };
      };
    };
}
