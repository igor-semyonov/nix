{self, ...}: {
  flake.nixosModules.programs-open-audible = {
    lib,
    pkgs,
    config,
    ...
  }: let
    cfg = config.igix.openaudible;
  in {
    options.igix.openaudible.enable =
      lib.mkEnableOption "OpenAudible, packaged from the upstream .deb";

    config = lib.mkIf cfg.enable {
      environment.systemPackages = [self.packages.${pkgs.stdenv.hostPlatform.system}.open-audible];
    };
  };
}
