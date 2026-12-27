{
  flake.nixosModules.hyprland = {
    pkgs,
    lib,
    config,
    ...
  }: let
    plasma = config.services.desktopManager.plasma6.enable;
  in {
    # Enable GDM display manager
    # services.displayManager.gdm.enable = true;

    # Call dbus-update-activation-environment on login
    services.xserver.updateDbusEnvironment = true;

    # Enables support for Bluetooth
    hardware.bluetooth = {
      enable = true;
      powerOnBoot = true;
    };

    # Plasma has Bluedevil; two agents would both answer pairing requests.
    services.blueman.enable = lib.mkIf (!plasma) true;

    # nixpkgs' Hyprland rather than the upstream flake: hyprlandPlugins are built
    # against it, so plugins always match, and it comes from the binary cache.
    programs.hyprland.enable = true;

    security.polkit.enable = true;
    security.pam.services.hyprlock = {};
    # Next to Plasma, KWallet already provides the secret service; a second one
    # from gnome-keyring would race it for org.freedesktop.secrets.
    services.gnome.gnome-keyring.enable = lib.mkIf (!plasma) true;
    security.pam.services.gdm.enableGnomeKeyring = lib.mkIf (!plasma) true;

    # List of Hyprland specific packages
    environment.systemPackages = with pkgs; [
      file-roller # archive manager
      gnome-calculator
      gnome-pomodoro
      gnome-text-editor
      loupe # image viewer
      nautilus # file manager
      seahorse # keyring manager
      totem # Video player

      brightnessctl
      grim
      hypridle
      hyprlock
      hyprpicker
      libnotify
      networkmanagerapplet
      pamixer
      slurp
      swaynotificationcenter
      wl-clipboard
      wlr-randr
      wlsunset
      anyrun
    ];
  };
}
