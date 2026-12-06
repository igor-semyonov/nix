{inputs, ...}: {
  # Beginner programming environment on the plain shell PATH, no devshells.
  flake.homeModules.programming-starter = {pkgs, ...}: {
    imports = [inputs.plasma-manager.homeModules.plasma-manager];

    home.packages = [
      (pkgs.python3.withPackages (ps: [
        # turtle (stdlib) and IDLE (`python3 -m idlelib`) need tkinter, which
        # nixpkgs splits out of the base interpreter.
        ps.tkinter
        ps.ipython
        ps.pygame-ce
      ]))
    ];

    programs.plasma = {
      enable = true;
      # KWin's focus stealing prevention opens turtle/tkinter windows behind
      # the terminal that launched them.
      window-rules = [
        {
          description = "Let tk windows take focus";
          match.window-class = {
            value = "tk";
            type = "exact";
            match-whole = false;
          };
          apply.fsplevel = {
            value = 0;
            apply = "force";
          };
        }
      ];
    };
  };
}
