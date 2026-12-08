{...}: {
  flake.nixosModules.wifi = {
    config,
    lib,
    ...
  }: let
    cfg = config.igix.wifi;
    # NetworkManager substitutes $VARS from environmentFiles; names must be
    # shell-safe, so derive them from the attribute name.
    envVar = name: "WIFI_PSK_" + lib.toUpper (lib.replaceStrings ["-"] ["_"] name);
  in {
    options.igix.wifi = {
      enable = lib.mkEnableOption "declarative NetworkManager WiFi profiles";
      backend = lib.mkOption {
        description = "Wifi backend";
        type = lib.types.enum [
          "wpa_supplicant"
          "iwd"
        ];
        default = "iwd";
      };
      networks = lib.mkOption {
        description = ''
          System-wide WiFi profiles, keyed by NetworkManager connection id.
          Being system connections with the PSK stored, they come up at boot
          before any login and need no per-user keyring.
        '';
        default = {};
        type = lib.types.attrsOf (lib.types.submodule {
          options = {
            ssid = lib.mkOption {
              type = lib.types.str;
              description = "Network SSID.";
            };
            pskSecret = lib.mkOption {
              type = lib.types.str;
              description = "sops secret holding the PSK.";
            };
            key-mgmt = lib.mkOption {
              type = lib.types.enum [
                "wpa-psk" # WPA2
                "sae" # WPA3
              ];
              default = "sae";
              description = "Key management: wpa-psk is WPA2, sae is WPA3.";
            };
            band = lib.mkOption {
              type = lib.types.nullOr (lib.types.enum ["a" "bg"]);
              default = null;
              description = "Restrict to 5 GHz (a) or 2.4 GHz (bg); null allows both.";
            };
            priority = lib.mkOption {
              type = lib.types.int;
              default = 0;
              description = "autoconnect-priority; higher wins when several are in range.";
            };
          };
        });
      };
    };
    config = lib.mkIf cfg.enable {
      hardware.enableRedistributableFirmware = true;

      sops.secrets = lib.mapAttrs' (_: net: lib.nameValuePair net.pskSecret {}) cfg.networks;
      sops.templates."wifi-credentials.env".content = lib.concatLines (
        lib.mapAttrsToList (name: net: "${envVar name}=${config.sops.placeholder.${net.pskSecret}}") cfg.networks
      );

      networking.networkmanager = {
        enable = true;
        wifi.backend = cfg.backend;
        ensureProfiles = {
          environmentFiles = [
            config.sops.templates."wifi-credentials.env".path
          ];
          profiles =
            lib.mapAttrs (name: net: {
              connection = {
                id = name;
                type = "wifi";
                autoconnect-priority = net.priority;
              };
              wifi =
                {
                  inherit (net) ssid;
                  mode = "infrastructure";
                }
                // lib.optionalAttrs (net.band != null) {inherit (net) band;};
              wifi-security = {
                inherit (net) key-mgmt;
                psk = "$" + envVar name;
              };
              ipv4.method = "auto";
              ipv6.method = "auto";
            })
            cfg.networks;
        };
      };
    };
  };
}
