{...}: {
  flake.nixosModules.console-fonts = {
    pkgs,
    lib,
    config,
    ...
  }: let
    # Terminus tops out at 16x32; spleen ships a precompiled 32x64 .psfu,
    # the largest the VT driver accepts. Costs box-drawing coverage (35
    # U+25xx glyphs vs Terminus's 58) -- TUI borders may fall back to ASCII.
    font = "${pkgs.spleen}/share/consolefonts/spleen-32x64.psfu";

    # systemd-vconsole-setup reads fonts back with KD_FONT_OP_GET, which is
    # capped at 32 rows (no KD_FONT_OP_GET_TALL), so with FONT= set to a
    # 64-row font it fails its font-support check and never copies the font
    # to the other VTs. Leave FONT= unset there and load it per VT with
    # setfont, which handles tall fonts. Hooked onto vconsole-setup, in both
    # initrd and stage 2, because udev restarts that unit on every vtcon add
    # (e.g. nvidia-drm taking over fbcon), which resets fonts.
    # `-`: VTs in KD_GRAPHICS (compositor, plymouth) refuse font changes.
    setfontLines = setfont:
      map (n: "-${setfont} -C /dev/tty${toString n} ${font}") (lib.range 1 6);

    initrdSetfont = "${config.boot.initrd.systemd.package.kbd}/bin/setfont";
  in {
    console = {
      font = null;
      enable = true;
      keyMap = "us";
      # useXkbConfig = true; # use xkb.options in tty.
    };

    systemd.services.systemd-vconsole-setup.serviceConfig.ExecStartPost =
      setfontLines "${pkgs.kbd}/bin/setfont";

    boot.initrd.systemd = {
      services.systemd-vconsole-setup.serviceConfig.ExecStartPost = setfontLines initrdSetfont;
      storePaths = [initrdSetfont font];
    };
  };
}
