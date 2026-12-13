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
    # initrd and stage 2.
    #
    # A framebuffer takeover (simpledrm -> nvidia-drm) resets every VT to a
    # built-in font but adds no vtcon, so upstream's 90-vconsole.rules does
    # not fire; restart vconsole-setup on fb add as well.
    # `-`: VTs in KD_GRAPHICS (compositor, plymouth) refuse font changes.
    setfontLines = setfont:
      map (n: "-${setfont} -C /dev/tty${toString n} ${font}") (lib.range 1 6);

    initrdSetfont = "${config.boot.initrd.systemd.package.kbd}/bin/setfont";

    fbRule = systemd: ''
      ACTION=="add", SUBSYSTEM=="graphics", KERNEL=="fb[0-9]*", RUN+="${systemd}/bin/systemctl --no-block restart systemd-vconsole-setup.service"
    '';
  in {
    console = {
      font = null;
      enable = true;
      keyMap = "us";
      # useXkbConfig = true; # use xkb.options in tty.
    };

    systemd.services.systemd-vconsole-setup.serviceConfig.ExecStartPost =
      setfontLines "${pkgs.kbd}/bin/setfont";
    services.udev.extraRules = fbRule config.systemd.package;

    boot.initrd.systemd = {
      services.systemd-vconsole-setup.serviceConfig.ExecStartPost = setfontLines initrdSetfont;
      storePaths = [initrdSetfont font];
    };
    boot.initrd.services.udev.rules = fbRule config.boot.initrd.systemd.package;
  };
}
