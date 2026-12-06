{
  inputs,
  self,
  ...
}: {
  # Alacritty and tofi launch hotkeys, shared by every Plasma user.
  flake.homeModules.plasma-launchers = {...}: {
    imports = [
      inputs.plasma-manager.homeModules.plasma-manager
      self.homeModules.tofi
    ];

    programs.plasma = {
      enable = true;
      hotkeys.commands = {
        launch-alacritty = {
          name = "Launch Alacritty";
          key = "Meta+T";
          command = "alacritty";
        };
        launch-tofi-drun = {
          name = "Launch Tofi";
          key = "Ctrl+Space";
          command = "tofi-drun --drun-launch=true";
        };
      };
    };
  };
}
