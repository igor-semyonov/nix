{...}: {
  flake.nixosModules.krdp = {
    lib,
    config,
    pkgs,
    ...
  }: let
    cfg = config.igix.krdp;
  in {
    options.igix.krdp = {
      enable = lib.mkEnableOption "KDE RDP server (krdp)";
      port = lib.mkOption {
        type = lib.types.port;
        default = 3389;
        description = "TCP port krdp listens on; must match the port set in System Settings › Remote Desktop.";
      };
      openFirewall = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = "Open the krdp port in the firewall.";
      };
      exclusiveMode = lib.mkOption {
        type = lib.types.bool;
        # krdp asks the display manager to switch to the greeter. SDDM starts a
        # second greeter on the session's VT, which takes the seat without
        # outputs or input and leaves the console dead until reboot. Plasma
        # Login Manager reactivates its existing greeter instead.
        default = false;
        description = "On connect, give the client virtual screens, switch the physical seat to the greeter, and unlock the session. When false, the client shares the existing screens.";
      };
    };

    config = lib.mkIf cfg.enable {
      environment.systemPackages = [pkgs.kdePackages.krdp];
      # Ships app-org.kde.krdpserver.service, which the Remote Desktop KCM
      # enables via `systemctl --user`; it must be on the unit search path.
      systemd.packages = [pkgs.kdePackages.krdp];
      # System-wide KConfig default; `[$i]` makes the key immutable so the KCM
      # cannot override it from ~/.config/krdpserverrc.
      environment.etc."xdg/krdpserverrc".text = ''
        [General]
        ExclusiveMode[$i]=${lib.boolToString cfg.exclusiveMode}
      '';
      networking.firewall.allowedTCPPorts = lib.mkIf cfg.openFirewall [cfg.port];
    };
  };
}
