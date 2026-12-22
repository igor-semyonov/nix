{...}: {
  flake.nixosModules.programs-steam = {
    pkgs,
    lib,
    includedUsers,
    ...
  }: {
    # Steam gaming platform configuration
    hardware.steam-hardware.enable = lib.mkForce false;
    programs.steam = {
      enable = true;
      package = pkgs.steam.override {
        extraEnv = {
          MANGOHUD = true;
          OBS_VKCAPTURE = true;
          RADV_TEX_ANISO = 16;
        };
        extraLibraries = p:
          with p; [
            atk
          ];
      };
      remotePlay.openFirewall = true;
      extest.enable = true;
    };
    # includedUsers is the consuming host's list; igix's own flake-level
    # users don't exist on hosts from other flakes.
    users.users = lib.genAttrs includedUsers (_: {
      packages = with pkgs; [
        protonup-qt
        mangohud
      ];
    });
  };
}
