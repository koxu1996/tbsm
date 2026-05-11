{
  description = "A pure bash session or application launcher. Inspired by cdm, tdm and krunner.";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
  };

  outputs = { self, nixpkgs, ... }:
  let
    supportedSystems = [ "x86_64-linux" "aarch64-linux" ];
    forAllSystems = nixpkgs.lib.genAttrs supportedSystems;
    pkgsFor = system: nixpkgs.legacyPackages.${system};

    mkTbsm = pkgs: pkgs.stdenv.mkDerivation {
      pname = "tbsm";
      version = "0.7";

      src = self;

      dontBuild = true;

      installPhase = ''
        runHook preInstall

        # Install binary
        install -Dm755 src/tbsm $out/bin/tbsm

        # Patch hardcoded doc path
        substituteInPlace $out/bin/tbsm \
          --replace-fail '/usr/share/doc/tbsm' "$out/share/doc/tbsm"

        # Install documentation
        install -Dm644 -t $out/share/doc/tbsm doc/*

        # Install themes
        install -Dm644 -t $out/etc/xdg/tbsm/themes themes/*

        runHook postInstall
      '';

      meta = with pkgs.lib; {
        description = "A pure bash session or application launcher";
        homepage = "https://github.com/loh-tar/tbsm";
        license = licenses.gpl2Plus;
        platforms = platforms.linux;
        maintainers = [];
      };
    };
  in
  {
    packages = forAllSystems (system:
      let
        tbsm = mkTbsm (pkgsFor system);
      in {
        tbsm = tbsm;
        default = tbsm;
      }
    );

    nixosModules.tbsm = { config, pkgs, lib, ... }:
    {
      options.tbsm = {
        enable = lib.mkOption {
          type = lib.types.bool;
          description = "Enable TBSM.";
          default = false;
        };

        defaultThemes = lib.mkOption {
          type = lib.types.bool;
          description = "Install TBSM default themes to /etc/xdg/tbsm/themes.";
          default = false;
        };

        autoStart = {
          enable = lib.mkOption {
            type = lib.types.bool;
            description = "Auto-start TBSM upon logging into a TTY.";
            default = false;
          };

          allowedTtys = lib.mkOption {
            type = lib.types.listOf lib.types.str;
            description = "List of TTYs where TBSM should launch, or [\"all\"] to launch on all TTYs.";
            default = [ "/dev/tty1" ];
            example = [ "all" ];
          };
        };

        config = lib.mkOption {
          type = lib.types.nullOr lib.types.str;
          description = "Configuration for TBSM (written to /etc/xdg/tbsm/tbsm.conf).";
          default = null;
          example = ''
            XserverArg="-quiet -nolisten tcp"
            verboseLevel=1
            theme=""
          '';
        };
      };

      config =
      let
        tbsm = self.packages.${pkgs.stdenv.hostPlatform.system}.tbsm;
        allowedTtys = lib.strings.concatMapStrings (x: " " + x) config.tbsm.autoStart.allowedTtys;
      in
      lib.mkIf config.tbsm.enable {
        environment.systemPackages = [ tbsm ];

        environment.etc = lib.attrsets.optionalAttrs config.tbsm.defaultThemes {
          "xdg/tbsm/themes".source = "${tbsm}/etc/xdg/tbsm/themes";
        } // lib.attrsets.optionalAttrs (config.tbsm.config != null) {
          "xdg/tbsm/tbsm.conf".text = config.tbsm.config;
        };

        environment.shellInit = lib.mkIf config.tbsm.autoStart.enable ''
          if [ -z "$DISPLAY" ]; then
            allowed_ttys="${allowedTtys}"
            current_tty=$(tty)
            if echo "$allowed_ttys" | grep -q "all"; then
              exec ${pkgs.bashInteractive}/bin/bash ${tbsm}/bin/tbsm </dev/tty >/dev/tty 2>&1
            elif echo "$allowed_ttys" | grep -q "$current_tty"; then
              exec ${pkgs.bashInteractive}/bin/bash ${tbsm}/bin/tbsm </dev/tty >/dev/tty 2>&1
            fi
          fi
        '';
      };
    };

    nixosModules.default = self.nixosModules.tbsm;

    homeManagerModules.tbsm = { config, pkgs, lib, ... }:
    {
      options.tbsm = {
        enable = lib.mkOption {
          type = lib.types.bool;
          description = "Enable TBSM.";
          default = false;
        };

        config = lib.mkOption {
          type = lib.types.nullOr lib.types.str;
          description = "Configuration for TBSM.";
          default = null;
          example = ''
            XserverArg="-quiet -nolisten tcp"
            verboseLevel=1
            theme=""
          '';
        };

        sessions = lib.mkOption {
          type = lib.types.listOf lib.types.attrs;
          description = ".desktop session entries.";
          default = [];
          example = [
            {
              Name = "Hyprland";
              Comment = "Start the Hyprland Wayland Compositor";
              Exec = "Hyprland";
              Type = "Application";
              DesktopNames = "Hyprland";
              Keywords = "wayland;compositor;hyprland;";
            }
          ];
        };

        defaultSession = lib.mkOption {
          type = lib.types.nullOr lib.types.str;
          description = "Default session (must match a Name in sessions).";
          default = null;
          example = "Hyprland";
        };
      };

      config =
      let
        tbsm = self.packages.${pkgs.stdenv.hostPlatform.system}.tbsm;

        nixToDesktopEntry = entry: (
          lib.attrsets.foldlAttrs (acc: name: value:
            acc + "${name}=${value}\n"
          ) "[Desktop Entry]\n" entry
        );

        sessions =
          assert (builtins.all (session: builtins.hasAttr "Name" session) config.tbsm.sessions)
            || throw "some `tbsm.sessions` entry doesn't have a `Name` attribute which is required";
          config.tbsm.sessions;

        defaultSession =
          assert (builtins.elem config.tbsm.defaultSession (map (session: session.Name) sessions))
            || throw "`tbsm.defaultSession = \"${config.tbsm.defaultSession}\"` is not defined in `tbsm.sessions`";
          config.tbsm.defaultSession;
      in
      lib.mkIf config.tbsm.enable {
        home.packages = [ tbsm ];

        home.file = lib.attrsets.optionalAttrs (config.tbsm.config != null) {
          ".config/tbsm/tbsm.conf".text = config.tbsm.config;
        } // {
          ".config/tbsm/blacklist/.keep".text = "";
          ".config/tbsm/whitelist/.keep".text = "";
        } //
        builtins.foldl' (acc: entry:
          acc // {
            ".config/tbsm/whitelist/${entry.Name}.desktop".text = nixToDesktopEntry entry;
          }
        ) {} sessions //
        lib.attrsets.optionalAttrs (config.tbsm.defaultSession != null) {
          ".config/tbsm/000-default-session.desktop".text = nixToDesktopEntry (
            builtins.elemAt (builtins.filter (entry: entry.Name == defaultSession) sessions) 0
          );
        };
      };
    };

    homeManagerModules.default = self.homeManagerModules.tbsm;
  };
}
