{self, ...}: {
  flake = {
    nixosModules.igix-desktop = {
      imports = with self.nixosModules; [
        common-desktop
        kde
        nix-ld
        sound
      ];
    };
    homeModules.igix-desktop-linux = {
      imports = with self.homeModules; [
        igix-desktop
        vivaldi
        kde
        qt
        gtk
        xdg
        flatpak
        easyeffects
        foliate
      ];
    };
    homeModules.igix-desktop-mac = {
      imports = [self.homeModules.igix-desktop];
    };
    homeModules.igix-desktop = {
      imports = with self.homeModules; [
        common-desktop

        alacritty
        kitty
        bash
        bat
        firefox
        matplotlib
        fastfetch
        gpg
        ssh
        starship
        tmux
        xresources
        rustfmt
        clang-format
        btop
        fzf
        mpv
        git
        mcp-servers
        claude-code
        antigravity
        flatten-pdf
      ];
    };
  };
}
