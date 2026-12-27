{inputs, ...}: {
  imports = [
    inputs.treefmt-nix.flakeModule
  ];
  perSystem = {...}: {
    treefmt = {
      projectRootFile = "flake.nix";
      programs = {
        alejandra.enable = true; # nix
        stylua.enable = true; # lua
        taplo.enable = true; # toml
        yamlfmt.enable = true;
        prettier.enable = true; # markdown
        shfmt = {
          enable = true;
          indent_size = 4;
        };
        # shellcheck.enable = true;
        # python, as nvim's conform: ruff_organize_imports, then ruff_format.
        ruff-check.enable = true;
        ruff-format.enable = true;
      };
      settings.formatter = {
        # Import sorting only, not every lint autofix.
        ruff-check = {
          options = ["--select" "I"];
          priority = 1;
        };
        ruff-format.priority = 2;
      };
    };
  };
}
