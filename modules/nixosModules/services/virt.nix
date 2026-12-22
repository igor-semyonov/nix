{...}: {
  flake.nixosModules.virt = {
    pkgs,
    lib,
    config,
    includedUsers,
    ...
  }: let
    cfg = config.igix.virtualisation;
  in {
    options.igix.virtualisation = {
      enable = lib.mkEnableOption "Enable virtualisation";
      hardware-interfaces = lib.mkOption {
        default = [];
        description = "The hardware interfaces to add to the bridge to which libvirtd will also be added.";
        type = lib.types.listOf lib.types.str;
      };
      spiceUSBRedirection.enable = lib.mkEnableOption "Enable spice usb redirection";
    };
    config = lib.mkIf cfg.enable (lib.mkMerge [
      {
        # includedUsers is the consuming host's list; igix's own flake-level
        # users don't exist on hosts from other flakes.
        users.users = lib.genAttrs includedUsers (_: {extraGroups = ["kvm" "libvirtd"];});
        programs.virt-manager.enable = true;
        virtualisation = {
          libvirtd = {
            enable = true;
            qemu = {
              vhostUserPackages = with pkgs; [virtiofsd];
              swtpm.enable = true;
            };
          };
          spiceUSBRedirection.enable = cfg.spiceUSBRedirection.enable;
        };

        environment.systemPackages = with pkgs; [
          dnsmasq
          OVMFFull
        ];
      }
      (lib.mkIf (cfg.hardware-interfaces != []) {
        virtualisation.libvirtd.allowedBridges = ["br0"];
        networking = {
          bridges.br0 = {
            interfaces = cfg.hardware-interfaces;
          };
          interfaces =
            {
              br0.useDHCP = true;
            }
            // builtins.listToAttrs (
              map (
                name: {
                  name = name;
                  value = {useDHCP = true;};
                }
              )
              cfg.hardware-interfaces
            );
        };
      })
    ]);
  };
}
