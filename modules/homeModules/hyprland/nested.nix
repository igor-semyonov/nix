# `nix run .#hyprland-<host> [-- <dir>]`: the host's Hyprland and plugins in a
# window of the current session. <dir> holds config.lua and eww/ (default: this
# flake's copy); pass the working tree to get Hyprland's reload-on-save.
{
  self,
  lib,
  ...
}: {
  perSystem = {
    pkgs,
    system,
    ...
  }: let
    hosts =
      lib.filterAttrs (
        _: host:
          host.pkgs.stdenv.hostPlatform.system
          == system
          && host.config.programs.hyprland.enable
      )
      self.nixosConfigurations;

    mkApp = hostname: host: let
      hmUsers = lib.attrValues host.config.home-manager.users;
      user = lib.findFirst (u: u.wayland.windowManager.hyprland.enable) null hmUsers;
      plugins = lib.optionals (user != null) user.wayland.windowManager.hyprland.plugins;
      pluginPath = p:
        if lib.isString p
        then p
        else "${p}/lib/lib${p.pname}.so";
      pluginLoads = lib.concatMapStrings (p: ''hl.plugin.load("${pluginPath p}")'' + "\n") plugins;
      hyprland = host.config.programs.hyprland.package;
    in {
      type = "app";
      meta.description = "Hyprland from ${hostname}'s config, nested in the current session";
      program = lib.getExe (pkgs.writeShellApplication {
        name = "hyprland-nested-${hostname}";
        runtimeInputs = [pkgs.coreutils];
        text = ''
          dir=$(realpath "''${1:-${./.}}")
          if [[ ! -f $dir/config.lua ]]; then
            echo "no config.lua in $dir" >&2
            exit 1
          fi
          if [[ $dir == *[\"\\]* ]]; then
            echo "unsupported characters in $dir" >&2
            exit 1
          fi

          tmp=$(mktemp -d)
          trap 'rm -rf "$tmp"' EXIT
          cat >"$tmp/hyprland.lua" <<LUA
          ${pluginLoads}package.path = "$dir/?.lua;" .. package.path
          require("config")
          LUA

          unset HYPRLAND_INSTANCE_SIGNATURE
          export PATH=${pkgs.eww}/bin:$PATH
          # Hyprland's nest detection misses this case, so it would export its
          # DISPLAY/WAYLAND_DISPLAY into the systemd/D-Bus activation env and
          # break every D-Bus-activated app in the host session.
          export HYPRLAND_NO_SD_VARS=1
          IGIX_HYPR_NESTED=1 IGIX_EWW_DIR=$dir/eww ${hyprland}/bin/Hyprland --config "$tmp/hyprland.lua"
        '';
      });
    };
  in {
    apps = lib.mapAttrs' (hostname: host: lib.nameValuePair "hyprland-${hostname}" (mkApp hostname host)) hosts;
  };
}
