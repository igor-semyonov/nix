{self, ...}: {
  flake.homeModules.hyprland = {
    pkgs,
    lib,
    ...
  }: {
    imports = with self.homeModules; [
      waybar
      anyrun
      tofi
    ];

    wayland.windowManager.hyprland.configType = "lua";
    # config.lua sets its own colours; stylix's settings land after it, in
    # hyprlang-style keys.
    stylix.targets.hyprland.enable = false;

    # Which-key overlay; config.lua starts the daemon, as a systemd unit would also
    # start under Plasma.
    programs.eww = {
      enable = true;
      yuckConfig = builtins.readFile ./eww/eww.yuck;
      scssConfig = builtins.readFile ./eww/eww.scss;
    };

    xdg.configFile = {
      "hypr/shaders/invert.frag".source = ./invert.frag;

      # Under a Lua config `hyprctl dispatch` evaluates its argument as Lua.
      "hypr/hypridle.conf".text = ''
        general {
          lock_cmd = pidof hyprlock || hyprlock
          before_sleep_cmd = loginctl lock-session
          after_sleep_cmd = hyprctl dispatch "hl.dsp.dpms({ action = 'on' })"
        }

        listener {
          timeout = 600
          on-timeout = loginctl lock-session
        }

        listener {
          timeout = 660
          on-timeout = hyprctl dispatch "hl.dsp.dpms({ action = 'off' })"
          on-resume = hyprctl dispatch "hl.dsp.dpms({ action = 'on' })"
        }
      '';
    };

    home.packages = [
      (pkgs.writeShellApplication {
        name = "power-menu";
        runtimeInputs = [pkgs.tofi pkgs.systemd];
        text = ''
          choice=$(printf '%s\n' lock suspend logout reboot shutdown | tofi --prompt-text 'power: ')
          case "$choice" in
          lock) loginctl lock-session ;;
          suspend) systemctl suspend ;;
          logout) hyprctl dispatch 'hl.dsp.exit()' ;;
          reboot) systemctl reboot ;;
          shutdown) systemctl poweroff ;;
          esac
        '';
      })
    ];

    wayland.windowManager.hyprland = {
      enable = true;
      package = null; # use the version from the nixos module
      portalPackage = null;

      # Built against nixpkgs' Hyprland, which the NixOS module also uses; a plugin
      # only loads into the exact Hyprland it was compiled for.
      plugins = [pkgs.hyprlandPlugins.hypr-darkwindow];
      extraLuaFiles.igix = ./config.lua;
      # Plasma brings its own polkit agent; this one only runs under Hyprland.
      extraConfig = ''
        hl.on("hyprland.start", function()
          hl.exec_cmd("${pkgs.hyprpolkitagent}/libexec/hyprpolkitagent")
        end)
      '';
    };

    programs = {
      hyprlock = {
        enable = true;
        # package = pkgs.hyprlock;
        settings = {
          "$font" = "FiraCode";

          general = {
            hide_cursor = true;
            grace = 2;
            fail_timeout = 500;
          };

          animations = {
            enabled = true;
            bezier = "linear, 1, 1, 0, 0";
            animation = [
              "fadeIn, 1, 5, linear"
              "fadeOut, 1, 5, linear"
              "inputFieldDots, 1, 2, linear"
            ];
          };

          background = {
            monitor = "";
            path = lib.mkForce "screenshot";
            blur_passes = 4;
            blur_size = 12;
            brightness = 0.35;
          };

          input-field = {
            monitor = "";
            size = "20%, 5%";
            outline_thickness = 3;
            inner_color = lib.mkDefault "rgba(0, 0, 0, 0.0) # no fill";

            outer_color = lib.mkDefault "rgba(33ccffee) rgba(00ff99ee) 45deg";
            check_color = lib.mkDefault "rgba(00ff99ee) rgba(ff6633ee) 120deg";
            fail_color = lib.mkDefault "rgba(ff6633ee) rgba(ff0066ee) 40deg";

            font_color = lib.mkDefault "rgb(143, 143, 143)";
            fade_on_empty = false;
            rounding = 15;

            font_family = lib.mkDefault "$font";
            placeholder_text = "Input password...";
            fail_text = "$PAMFAIL";

            # uncomment to use a letter instead of a dot to indicate the typed password
            # dots_text_format = *
            # dots_size = 0.4
            dots_spacing = 0.3;

            # uncomment to use an input indicator that does not show the password length (similar to swaylock's input indicator)
            # hide_input = true

            position = "0, -20";
            halign = "center";
            valign = "center";
          };

          label = [
            # TIME
            {
              monitor = "";
              text = "$TIME # ref. https://wiki.hyprland.org/Hypr-Ecosystem/hyprlock/#variable-substitution";
              font_size = 256;
              font_family = "$font";

              position = "0, -50px";
              halign = "center";
              valign = "top";
            }
          ];

          # keyboard layout
          # label {
          #     monitor =
          #     text = $LAYOUT[en,ru]
          #     font_size = 24
          #     onclick = hyprctl switchxkblayout all next

          #     position = 250, -20
          #     halign = center
          #     valign = center
          # }
        };
      };
    };

    # dconf.settings = {
    #   "org/blueman/general" = {
    #     "plugin-list" = lib.mkForce ["!StatusNotifierItem"];
    #   };

    #   "org/blueman/plugins/powermanager" = {
    #     "auto-power-on" = true;
    #   };

    #   "org/gnome/calculator" = {
    #     "accuracy" = 9;
    #     "angle-units" = "degrees";
    #     "base" = 10;
    #     "button-mode" = "basic";
    #     "number-format" = "automatic";
    #     "show-thousands" = false;
    #     "show-zeroes" = false;
    #     "source-currency" = "";
    #     "source-units" = "degree";
    #     "target-currency" = "";
    #     "target-units" = "radian";
    #     "window-maximized" = false;
    #   };

    #   "org/gnome/desktop/interface" = {
    #     "color-scheme" = "prefer-dark";
    #     "cursor-theme" = "Bibata-Original-Amber-Right";
    #     "font-name" = "Roboto 14";
    #     "icon-theme" = "Papirus-Dark";
    #   };

    #   "org/gnome/desktop/wm/preferences" = {
    #     "button-layout" = lib.mkForce "";
    #   };

    #   "org/gnome/nautilus/preferences" = {
    #     "default-folder-viewer" = "list-view";
    #     "migrated-gtk-settings" = true;
    #     "search-filter-time-type" = "last_modified";
    #     "search-view" = "list-view";
    #   };

    #   "org/gnome/nm-applet" = {
    #     "disable-connected-notifications" = true;
    #     "disable-vpn-notifications" = true;
    #   };

    #   "org/gtk/gtk4/settings/file-chooser" = {
    #     "show-hidden" = true;
    #   };

    #   "org/gtk/settings/file-chooser" = {
    #     "date-format" = "regular";
    #     "location-mode" = "path-bar";
    #     "show-hidden" = true;
    #     "show-size-column" = true;
    #     "show-type-column" = true;
    #     "sort-column" = "name";
    #     "sort-directories-first" = false;
    #     "sort-order" = "ascending";
    #     "type-format" = "category";
    #     "view-type" = "list";
    #   };
    # };
  };
}
