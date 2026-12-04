{...}: {
  # Bare neovim plus a starter config the user owns and edits by hand. The
  # config is copied (not symlinked into the store) only when ~/.config/nvim is
  # absent, so later switches never clobber the user's edits.
  flake.homeModules.nvim-starter = {
    pkgs,
    lib,
    config,
    ...
  }: let
    target = "${config.xdg.configHome}/nvim";
  in {
    home.packages = [pkgs.neovim];
    home.sessionVariables = {
      EDITOR = "nvim";
      VISUAL = "nvim";
    };

    home.activation.nvimStarter = lib.hm.dag.entryAfter ["writeBoundary"] ''
      if [ ! -e "${target}" ]; then
        run mkdir -p "$(dirname "${target}")"
        run cp -r --no-preserve=mode,ownership ${./config} "${target}"
      fi
    '';
  };
}
