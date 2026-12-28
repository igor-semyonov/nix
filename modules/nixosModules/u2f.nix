{...}: {
  flake.nixosModules.u2f = {
    lib,
    config,
    ...
  }: let
    cfg = config.igix.u2f;
  in {
    options.igix.u2f = {
      enable = lib.mkEnableOption "Enable u2f login using yubikey for the given users using the specified yubikey";
      sharedId = lib.mkOption {
        type = lib.types.singleLineStr;
        default = "pam://igix";
        description = "The shared id used to generate the u2f keys";
      };
      userKeys = lib.mkOption {
        description = "Attrset of users to list of keys for each user. The keys are generated using `pamu2fcfg -o pam://<sharedid>`";
        type = lib.types.attrsWith {
          elemType = lib.types.listOf lib.types.singleLineStr;
          placeholder = "username";
        };
        default = {
          igor = [
            "b4BNgldsZhyV6AqJe12pB9iQK91y2Cr5BV34v1yl59Qg5UJRxW7bnjQWuOc3Rk5Fgpumo4zSVPdcNoA7OJfgOQ==,GjTum3zXi2oCpA6UsHu2LlgFWn8n4ruV/fV2ZWku5W3QKkWyanjIbW9L6HL5U4ycKaagdwxrvT3Yt4fHaIriWQ==,es256,+presence" # main
            "cohCmzUQUhBfal8rIjBdwRGp62TOhYmEw0OgS/D0XQzeCTxDaii/ftHwlkACXU3c1S17HdmdMFKBf5OYpnuOiw==,0Wbp+SrwTTlOU/2Ogq0tC2oh+emSYNPBcl3QznOyONqXSMDt6AudB0Dzq1uYRDRxj3++PUUeOxIONiAImGmh6g==,es256,+presence" # backup
          ];
        };
      };
      authfile = lib.mkOption {
        type = lib.types.singleLineStr;
        default = "u2f-mappings";
        description = "The global u2f keys/mappings file specified relative to /etc/";
      };
      debug = lib.mkEnableOption "Turn on pam u2f debugging";
    };
    config = lib.mkIf cfg.enable {
      security.pam = {
        u2f = {
          enable = true;
          control = "sufficient";
          settings = {
            cue = true;
            debug = cfg.debug;
            appID = cfg.sharedId;
            origin = cfg.sharedId;
            authfile = "/etc/${cfg.authfile}";
          };
        };
        # The display managers' auth is `substack login` with default rules off,
        # so their own u2fAuth is ignored. Point that substack at a password-only
        # copy of login instead: a key touch would skip kwallet-pam's unlock.
        services = let
          viaPassword = lib.mkForce "login-password";
        in {
          login-password = {
            u2fAuth = false;
            inherit (config.security.pam.services.login) kwallet;
          };
          sddm = lib.mkIf config.services.displayManager.sddm.enable {
            rules.auth.login.modulePath = viaPassword;
          };
          plasmalogin = lib.mkIf config.services.displayManager.plasma-login-manager.enable {
            rules.auth.login.modulePath = viaPassword;
          };
        };
      };
      environment.etc.${cfg.authfile}.text =
        lib.strings.join "\n"
        (
          lib.mapAttrsToList (
            user: keys: lib.strings.join ":" ([user] ++ keys)
          )
          cfg.userKeys
        );
    };
  };
}
