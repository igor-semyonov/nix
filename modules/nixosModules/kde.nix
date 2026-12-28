{self, ...}: {
  flake.nixosModules.kde = {
    pkgs,
    lib,
    config,
    ...
  }: let
    wallpaper = "${self}/assets/wallpaper.jpg";
    cfg = config.igix.kde;
  in {
    options.igix.kde = {
      loginManager = lib.mkOption {
        type = lib.types.enum ["sddm" "plasma-login-manager"];
        default = "sddm";
        description = "Display manager for the Plasma desktop. Switching takes effect after a reboot.";
      };
      loginThemeUser = lib.mkOption {
        type = lib.types.nullOr lib.types.str;
        default = null;
        description = ''
          User whose Plasma look (colours, fonts, cursor, keyboard layout, monitor
          layout) is copied to Plasma Login Manager at boot, replacing the manual
          sync in System Settings › Login Screen. Null leaves the greeter alone.
        '';
      };
    };

    config = lib.mkMerge [
      (lib.mkIf (cfg.loginManager == "plasma-login-manager") {
        services.displayManager.plasma-login-manager.enable = true;
        # Nested KConfig group; the module's INI generator escapes the brackets.
        environment.etc."plasmalogin.conf.d/50-wallpaper.conf".text = ''
          [Greeter][Wallpaper][org.kde.image][General]
          Image=file://${wallpaper}
        '';
      })
      (lib.mkIf (cfg.loginManager == "plasma-login-manager" && cfg.loginThemeUser != null) {
        # Same file set as the KCM's sync action. Files are read as the user so
        # a symlink in their ~/.config cannot expose root-only files.
        systemd.services.plasmalogin-theme-sync = {
          description = "Copy ${cfg.loginThemeUser}'s Plasma look to Plasma Login Manager";
          wantedBy = ["plasmalogin.service"];
          before = ["plasmalogin.service"];
          unitConfig.RequiresMountsFor = [config.users.users.${cfg.loginThemeUser}.home];
          serviceConfig.Type = "oneshot";
          path = [pkgs.coreutils pkgs.util-linux];
          script = let
            src = "${config.users.users.${cfg.loginThemeUser}.home}/.config";
            dst = "${config.users.users.plasmalogin.home}/.config";
          in ''
            install -d -o plasmalogin -g plasmalogin -m 0755 ${dst} ${dst}/fontconfig
            rm -rf ${config.users.users.plasmalogin.home}/.cache
            for f in kdeglobals plasmarc plasma-localerc kcminputrc kxkbrc kwinoutputconfig.json fontconfig/fonts.conf; do
              tmp=$(mktemp)
              if runuser -u ${cfg.loginThemeUser} -- cat "${src}/$f" >"$tmp" 2>/dev/null; then
                install -o plasmalogin -g plasmalogin -m 0644 "$tmp" "${dst}/$f"
              else
                rm -f "${dst}/$f"
              fi
              rm -f "$tmp"
            done
          '';
        };
      })
      {
        # Enable KDE
        services.displayManager.sddm = {
          enable = cfg.loginManager == "sddm";
          # enableHidpi = true;
          # settings.Theme.CursorTheme = "Yaru";
          # settings.Theme.CursorTheme = "Bibata-Original-Amber-Right";
          wayland.enable = true;
        };
        services.desktopManager.plasma6.enable = true;

        environment.systemPackages = [
          # pkgs.yaru-theme
          pkgs.bibata-cursors
          (pkgs.writeTextDir "share/sddm/themes/breeze/theme.conf.user" ''
            [General]
            background=${wallpaper};
            type=image
          '')
          pkgs.kdePackages.kcolorchooser
        ];

        # Excluding some KDE applications from the default install
        environment.plasma6.excludePackages = with pkgs.kdePackages; [
          ark
          baloo-widgets
          elisa
          # ffmpegthumbs
          kate
          # khelpcenter
          konsole
          krdp
          plasma-browser-integration
          # xwaylandvideobridge
        ];

        # Disabled redundant services
        systemd.user.services = {
          "app-org.kde.discover.notifier@autostart".enable = false;
          "app-org.kde.kalendarac@autostart".enable = false;
        };
      }
    ];
  };
}
