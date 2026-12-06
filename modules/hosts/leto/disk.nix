{inputs, ...}: {
  flake.nixosModules.leto-disks = {lib, ...}: let
    # Physical offset of /swap/swapfile, known only after install:
    #   btrfs inspect-internal map-swapfile -r /swap/swapfile
    # Until set, systemd's initrd resumes via the HibernateLocation EFI
    # variable it writes at hibernate time.
    resumeOffset = 533760;
  in {
    imports = [inputs.disko.nixosModules.disko];

    boot = {
      resumeDevice = "/dev/mapper/crypt-root";
      kernelParams = lib.optional (resumeOffset != null) "resume_offset=${toString resumeOffset}";
    };

    disko.devices.disk.main = {
      type = "disk";
      device = "/dev/disk/by-id/ata-APPLE_SSD_SM0512G_S2ZCNY0H912083";
      content = {
        type = "gpt";
        partitions = {
          esp = {
            priority = 1;
            name = "esp";
            size = "${toString (1024 * 1024)}K";
            type = "EF00";
            content = {
              type = "filesystem";
              format = "vfat";
              extraArgs = ["-F" "32"];
              mountpoint = "/boot";
              mountOptions = ["umask=0077"];
            };
          };
          root = {
            name = "root";
            size = "100%";
            content = {
              type = "luks";
              name = "crypt-root";
              # Format-time only; uploaded by nixos-anywhere --disk-encryption-keys.
              passwordFile = "/tmp/leto-luks.key";
              # FIDO2 is enrolled after install with systemd-cryptenroll.
              settings = {
                allowDiscards = true;
                crypttabExtraOpts = ["fido2-device=auto"];
              };
              content = {
                type = "btrfs";
                extraArgs = ["-f"];
                subvolumes = let
                  # compress, not compress-force: the heuristic skips
                  # incompressible data, sparing the Haswell CPU.
                  sharedMountOptions = [
                    "compress=zstd:3"
                    "noatime"
                  ];
                in {
                  "@" = {
                    mountpoint = "/";
                    mountOptions = sharedMountOptions;
                  };
                  "@home" = {
                    mountpoint = "/home";
                    mountOptions = sharedMountOptions;
                  };
                  "@nix" = {
                    mountpoint = "/nix";
                    mountOptions = sharedMountOptions;
                  };
                  # No mountOptions: btrfs swapfiles reject compression.
                  # Sized above 16 GiB of RAM so hibernation always fits.
                  "@swap" = {
                    mountpoint = "/swap";
                    swap.swapfile.size = "${toString (17 * 1024 * 1024)}K";
                  };
                };
              };
            };
          };
        };
      };
    };
  };
}
