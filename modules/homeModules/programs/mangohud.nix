{...}: {
  flake.homeModules.mangohud = {
    config,
    options,
    lib,
    ...
  }: {
    options.igix.mangohud.enable = lib.mkEnableOption "MangoHud with the igix overlay layout and keybinds";

    config = lib.mkIf config.igix.mangohud.enable (lib.mkMerge [
      {
        # Not session-wide: Steam's extraEnv sets MANGOHUD=1, so only games get the overlay.
        programs.mangohud = {
          enable = true;
          settings = {
            gpu_stats = true;
            gpu_temp = true;
            gpu_core_clock = true;
            gpu_mem_clock = true;
            gpu_power = true;
            cpu_stats = true;
            cpu_temp = true;
            cpu_mhz = true;
            fps = true;
            frametime = true;
            frame_timing = true;
            histogram = true;

            font_size = 64;
            position = "bottom-left";
            round_corners = 82;

            toggle_hud = "Shift_D+F1";
            toggle_hud_position = "Shift_D+F2";
            upload_log = "Shift_D+F3";
            toggle_logging = "Shift_D+F4";
            toggle_fps_limit = "Shift_D+F5";
            reload_cfg = "Shift_D+F6";
          };
        };
      }
      # stylix's font_scale=1.33 would inflate font_size; keep its colors/opacity.
      # Gated on `options` since standalone homeConfigurations lack stylix.
      (lib.optionalAttrs (options ? stylix) {
        stylix.targets.mangohud.fonts.enable = false;
      })
    ]);
  };
}
