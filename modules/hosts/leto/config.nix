{
  buildNixos,
  inputs,
  self,
  lib,
  ...
}: let
  hostname = "leto";
  system = "x86_64-linux";
  includedUsers = ["igor" "kaladin"];
  sshKeys = [
    "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIH5gmBdZsP86dXIL7P/Wb+mBtXO/1xqqKMNKKqLr8SJZ igor@boxy"
  ];
  groups = {};
  nixosHomeManagerModule = true;
  homeModules = [
    {programs.alacritty.settings.font.size = lib.mkForce 56.0;}
    self.homeModules.mangohud
    {igix.mangohud.enable = true;}
  ];
  nixosModules = with self.nixosModules; [
    common-desktop
    secrets
    leto-disks
    wifi
    {
      # iwd mishandles brcmfmac's firmware offloads: it failed auth (status 16)
      # on the nearby AP and settled on a distant 2.4 GHz one.
      igix.wifi = {
        enable = true;
        backend = "wpa_supplicant";
        networks.UFP-40-Kids = {
          ssid = "UFP-40-Kids";
          pskSecret = "wifi-ufp-40-kids";
          key-mgmt = "wpa-psk";
          # BCM43602 with Apple's board config and the 2015 firmware associates
          # on 2.4 GHz but drops nearly all traffic; 5 GHz is solid.
          band = "a";
        };
      };

      # feature_disable=0x82000 drops firmware SAE/supplicant offload so
      # wpa_supplicant runs the handshake; roamoff=1 disables firmware roaming.
      # In modprobe options so the post-resume reload keeps them.
      boot.extraModprobeConfig = ''
        options brcmfmac feature_disable=0x82000 roamoff=1
      '';
    }
    (
      {pkgs, ...}: {
        # The firmware intermittently wedges on resume (every ioctl times out
        # until reboot); unloading before sleep forces a clean firmware download.
        powerManagement = {
          powerDownCommands = "${pkgs.kmod}/bin/rmmod brcmfmac_wcc brcmfmac || true";
          resumeCommands = "${pkgs.kmod}/bin/modprobe brcmfmac";
        };

        # amdgpu (SI/Verde) fails the gfx ring test on every S3 and S4 resume
        # (radeon corrupts the panel instead), so the panel runs on the Intel
        # iGPU. gpu-power-prefs=1 makes the firmware boot with the gmux on IGD;
        # the EFI stub already calls apple_set_os, which keeps the iGPU visible.
        # Revert: write 00 instead of 01, or NVRAM reset (Cmd+Opt+P+R).
        systemd.services.gpu-power-prefs-igd = {
          description = "Boot with the gmux switched to the Intel iGPU";
          wantedBy = ["multi-user.target"];
          serviceConfig.Type = "oneshot";
          path = [pkgs.coreutils pkgs.e2fsprogs];
          script = ''
            var=/sys/firmware/efi/efivars/gpu-power-prefs-fa4ce28d-b62f-4c99-9cc3-6815686e30f9
            # 4-byte attributes (NV|BS|RT), then the value.
            want=$(printf '\x07\x00\x00\x00\x01\x00\x00\x00' | od -An -tx1)
            if [ "$(od -An -tx1 "$var" 2>/dev/null)" != "$want" ]; then
              if [ -e "$var" ]; then chattr -i "$var"; fi
              printf '\x07\x00\x00\x00\x01\x00\x00\x00' > "$var"
            fi
          '';
        };
      }
    )

    # power management
    (
      {pkgs, ...}: {
        # Ensure the debugfs is mounted (required for vgaswitcheroo)
        # fileSystems."/sys/kernel/debug" = {
        #   device = "debugfs";
        #   fsType = "debugfs";
        # };

        # # Create a service to power off the dGPU on boot
        # systemd.services.disable-dgpu = {
        #   description = "Power off the AMD dGPU via vga_switcheroo";
        #   wantedBy = ["multi-user.target"];
        #   after = ["sys-kernel-debug.mount"];
        #   before = ["display-manager.service"];
        #   serviceConfig = {
        #     Type = "oneshot";
        #     # ExecStart = "${pkgs.bash}/bin/bash -c 'echo OFF > /sys/kernel/debug/vgaswitcheroo/switch'";
        #     ExecStart = "${pkgs.bash}/bin/bash -c 'echo IGD > /sys/kernel/debug/vgaswitcheroo/switch && echo OFF > /sys/kernel/debug/vgaswitcheroo/switch'";
        #     RemainAfterExit = "yes";
        #   };
        # };

        services = {
          # Disable the default power profiles daemon (conflicts with TLP)
          power-profiles-daemon.enable = false;
          tlp = {
            # Enable TLP for aggressive power management
            enable = true;
            settings = {
              CPU_SCALING_GOVERNOR_ON_AC = "performance";
              CPU_SCALING_GOVERNOR_ON_BAT = "powersave";

              CPU_ENERGY_PERF_POLICY_ON_AC = "performance";
              CPU_ENERGY_PERF_POLICY_ON_BAT = "balance_performance";

              CPU_BOOST_ON_AC = 1;
              CPU_BOOST_ON_BAT = 1;

              # Enable PCIe runtime power management (helps power down unused devices)
              RUNTIME_PM_ON_AC = "auto";
              RUNTIME_PM_ON_BAT = "auto";

              # brcmfmac power save stalls throughput.
              WIFI_PWR_ON_AC = "off";
              WIFI_PWR_ON_BAT = "off";
            };
          };
          thermald.enable = true;
          # mbpfan 2.4.0 looks for fan controls in applesmc.768/, which kernel 7.3
          # moved to applesmc.768/hwmon/hwmonN/; the SMC drives the fans meanwhile.
          # nixos-hardware's apple profile enables it by default, hence the explicit false.
          mbpfan.enable = false;
          # mbpfan = {
          #   enable = true;
          #   settings = {
          #     general = {
          #       polling_interval = 1;
          #       low_temp = 55;
          #       high_temp = 80;
          #       max_temp = 85;
          #     };
          #   };
          # };
        };

        # Enable PowerTop auto-tuning on boot
        powerManagement.powertop = {
          enable = true;
          # --auto-tune re-enables wifi power save.
          postStart = ''
            for d in /sys/class/net/*/wireless; do
              ${pkgs.iw}/bin/iw dev "$(basename "$(dirname "$d")")" set power_save off || true
            done
          '';
        };
        networking.networkmanager.wifi.powersave = false;

        # intel internal graphics
        boot.kernelParams = [
          "i915.enable_fbc=1"
          # pcie_aspm=force: suspected in amdgpu's post-resume sdma0 timeout.
          # "pcie_aspm=force"
          "nmi_watchdog=0"
        ];
        # mbpfan reads sensors from these.
        boot.kernelModules = ["coretemp" "applesmc"];
      }
    )

    kde

    programs-prism-launcher
    programs-steam

    uxplay
    u2f
    {igix.u2f.enable = true;}

    inputs.hardware.nixosModules.apple-macbook-pro-11-5
    # facetimehd <= 0.7.2 calls strncpy, removed in kernel 7.2. Upstream fix
    # (patjak/facetimehd#335) is merged but untagged; drop once nixpkgs ships it.
    {
      nixpkgs.overlays = [
        (final: prev: {
          linuxPackages_latest = prev.linuxPackages_latest.extend (kfinal: kprev: {
            facetimehd = kprev.facetimehd.overrideAttrs (old: {
              patches =
                (old.patches or [])
                ++ [
                  (final.fetchpatch {
                    url = "https://github.com/patjak/facetimehd/commit/05b8f99220be2f449eebf772f8a860ce8fdd5775.patch";
                    hash = "sha256-xUxOhYG4OsJFhzkaHM+nnTefJD6kX+hjRA8PZURV/Vc=";
                  })
                ];
            });
          });
        })
      ];
    }
    # inputs.hardware.nixosModules.common-gpu-amd-southern-islands
    # inputs.hardware.nixosModules.common-pc-ssd
    (
      {config, ...}: {
        sops.secrets = {
          # leto-wg-privkey = {};
          kaladin-pw.neededForUsers = true;
        };
        users.users = {
          igor = {
            hashedPasswordFile = config.sops.secrets.igor-pw.path;
            openssh.authorizedKeys.keys = sshKeys;
          };
          kaladin = {
            hashedPasswordFile = config.sops.secrets.kaladin-pw.path;
            openssh.authorizedKeys.keys = sshKeys;
          };
          root.openssh.authorizedKeys.keys = sshKeys;
        };
        security.sudo.extraRules = [
          {
            users = ["igor"];
            commands = [
              {
                command = "ALL";
                options = ["NOPASSWD"];
              }
            ];
          }
        ];

        nix.settings = {
          download-buffer-size = 8 * 1024 * 1024 * 1024;
          cores = 8;
          max-jobs = 8;
        };
        nix.gc = {
          automatic = true;
          dates = "weekly";
          options = "--delete-older-than 14d";
        };

        nix.settings.trusted-users = ["igor"];
        # common restricts the daemon to @wheel; kaladin needs it for home-manager activation.
        nix.settings.allowed-users = ["kaladin"];

        boot = {
          kernelParams = [
            "quiet"
            "splash"
            "rd.udev.log_level=3"
            "8250.nr_uarts=0"
            # amdgpu isn't in the initrd, so plymouth otherwise waits its full
            # DeviceTimeout (8 s) for a native KMS device before showing the
            # LUKS prompt on simpledrm.
            "plymouth.use-simpledrm"
          ];
          plymouth.enable = lib.mkForce true;
          loader = {
            efi = {
              canTouchEfiVariables = true;
              efiSysMountPoint = "/boot";
            };
            timeout = 5;
            systemd-boot = {
              enable = true;
              configurationLimit = 6;
            };
          };
        };

        nixpkgs.config = {
          cudaSupport = false;
        };

        hardware = {
          bluetooth = {
            enable = true;
            powerOnBoot = true;
          };
          # firmware = [
          #   (pkgs.stdenvNoCC.mkDerivation {
          #     name = "broadcom-mac-wifi-firmware";
          #     # Fetching a community-hosted copy of the Apple NVRAM text file
          #     # src = pkgs.fetchurl {
          #     #   url = "https://raw.githubusercontent.com/dali99/macbookpro11-4/master/brcmfmac43602-pcie.txt";
          #     #   hash = "";
          #     # };
          #     src = pkgs.fetchurl {
          #       url = "https://gist.githubusercontent.com/cristianmiranda/ba9d64b4324f0803d9422d765de62252/raw/brcmfmac43602-pcie.txt";
          #       hash = "sha256-+86fiYd1nurBLjbXJjfQgJRRV6lcZsKc6C28nKobGKE=";
          #     };
          #     dontUnpack = true;
          #     installPhase = ''
          #       mkdir -p $out/lib/firmware/brcm

          #       # The kernel specifically requested this file name in your dmesg logs
          #       cp $src "$out/lib/firmware/brcm/brcmfmac43602-pcie.Apple Inc.-MacBookPro11,5.txt"

          #       # Also create the generic fallback name just in case
          #       cp $src $out/lib/firmware/brcm/brcmfmac43602-pcie.txt
          #     '';
          #   })
          # ];
          enableAllFirmware = true;
          enableAllHardware = true;
          graphics = {
            enable = true;
          };
        };

        # # common-desktop disables NetworkManager-wait-online, so this starts
        # # before WiFi is up and the endpoint fails to resolve; retry instead.
        # systemd.services.wg-quick-fidler = {
        #   serviceConfig = {
        #     Restart = "on-failure";
        #     RestartSec = 5;
        #   };
        #   unitConfig.StartLimitIntervalSec = 0;
        # };

        # networking = {
        #   wg-quick = {
        #     interfaces = {
        #       fidler = {
        #         autostart = true;
        #         address = ["10.0.0.11/32"];
        #         listenPort = 51820;
        #         privateKeyFile = config.sops.secrets.leto-wg-privkey.path;
        #         peers = [
        #           {
        #             publicKey = "yPTvlsTZnzAxfn2GxrvSQX5/ymcsSFqSLtHiJ7zJITc=";
        #             allowedIPs = [
        #               "10.0.0.0/24"
        #               "192.168.50.0/24"
        #             ];
        #             endpoint = "nalgor.net:41883";
        #             persistentKeepalive = 25;
        #           }
        #         ];
        #       };
        #     };
        #   };
        # };

        system.stateVersion = "25.11";
      }
    )
  ];
  nixosVmModules = [];
  hardware-configuration = (
    {
      config,
      lib,
      modulesPath,
      ...
    }: {
      imports = [
        (modulesPath + "/hardware/network/broadcom-43xx.nix")
        (modulesPath + "/installer/scan/not-detected.nix")
      ];

      boot.initrd.availableKernelModules = ["xhci_pci" "ahci" "usbhid" "usb_storage" "sd_mod"];
      boot.initrd.kernelModules = [];
      boot.kernelModules = ["kvm-intel"];

      nixpkgs.hostPlatform = lib.mkDefault "x86_64-linux";
      hardware.cpu.intel.updateMicrocode = lib.mkDefault config.hardware.enableRedistributableFirmware;
    }
  );
  result = buildNixos {
    inherit
      system
      hostname
      includedUsers
      groups
      hardware-configuration
      nixosHomeManagerModule
      nixosModules
      nixosVmModules
      homeModules
      ;
  };
in {inherit (result) flake perSystem;}
