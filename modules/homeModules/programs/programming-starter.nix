{...}: {
  # Beginner programming environment on the plain shell PATH, no devshells.
  flake.homeModules.programming-starter = {pkgs, ...}: {
    home.packages = [
      (pkgs.python3.withPackages (ps: [
        # turtle (stdlib) and IDLE (`python3 -m idlelib`) need tkinter, which
        # nixpkgs splits out of the base interpreter.
        ps.tkinter
        ps.ipython
        ps.pygame-ce
      ]))
    ];
  };
}
