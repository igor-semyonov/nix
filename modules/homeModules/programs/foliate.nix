{...}: {
  flake.homeModules.foliate = {
    config,
    lib,
    ...
  }: {
    # Foliate's book view is a WebKit page with no ::selection rule, so
    # stylix's GTK accent never reaches it. Read once at startup; restart
    # Foliate after a switch. Skipped without stylix (see firefox.nix).
    xdg.configFile."com.github.johnfactotum.Foliate/user-stylesheet.css" = lib.mkIf (config.lib ? stylix) {
      text = let
        c = config.lib.stylix.colors.withHashtag;
      in ''
        ::selection {
          background-color: ${c.base0D} !important;
          color: ${c.base00} !important;
        }
      '';
    };
  };
}
