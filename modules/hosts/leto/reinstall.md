# leto — reinstall plan (nixos-anywhere over a wired link)

Target: MacBookPro11,5, 16 GiB RAM, `ata-APPLE_SSD_SM0512G_S2ZCNY0H912083`
(466G), WiFi only (`brcmfmac`), installed over a USB Ethernet adapter. Today: ext4 on LUKS + separate LUKS swap.
Goal: btrfs (zstd) on one LUKS volume, 17 GiB swapfile with hibernation,
sops identity preserved.

Commands run from boxy unless marked **[leto]** or **[installer]**.

Wired, not WiFi: nixos-anywhere kexecs into its installer image, which
re-applies the running system's addresses and routes to the same interfaces
but has no WiFi credentials. A wired link comes back on its own; WiFi does
not.

---

## 0. Repo prerequisites

All of these must be in the flake before step 4, or the build fails or the
install comes up broken.

**sops-secrets repo:**

1. `.sops.yaml` — a `leto.yaml` rule for the LUKS passphrase, **above** the
   catch-all `^[^.]*\.(yaml|...)$` rule: sops uses the first matching rule,
   and the catch-all would also encrypt to billy. Done: `leto.yaml` holds
   `luks`, encrypted to `admin_igor_boxy`, `server_boxy`, `admin_igor_leto`,
   `server_leto`.

2. `default.yaml` — add `kaladin-pw` (`mkpasswd -m yescrypt`). sops-nix
   validates referenced keys at build time, so leto doesn't build without it.
   Optionally re-hash `igor-pw` with yescrypt too.

3. Check `igor-pw` matches the password you intend to use. It has never been
   applied to any host, and it becomes the only login on leto:

   ```bash
   hash=$(sops -d --extract '["igor-pw"]' default.yaml)
   read -rsp 'password: ' pw; echo
   HASH="$hash" PW="$pw" perl -e 'print crypt($ENV{PW}, $ENV{HASH}) eq $ENV{HASH} ? "match\n" : "NO match\n"'
   unset pw hash
   ```

**nix repo:** bump the input (`nix flake update sops-secrets`), commit, then:

```bash
nix eval --raw .#nixosConfigurations.leto.config.system.build.toplevel.drvPath
nix build --dry-run .#nixosConfigurations.leto.config.system.build.toplevel
```

The dry run lists what boxy will compile. Expect only small local derivations
(patched facetimehd, v4l2loopback, sops manifests). Anything large means a
cache miss, so investigate before starting.

---

## 1. Backups [leto → boxy]

Durable location, not `/tmp`. Root SSH already works, so no sudo is needed.

```bash
export LETO_IP=<wired address>   # see step 3
mkdir -p ~/leto-backup && chmod 700 ~/leto-backup

# Host keys: leto's sops identity (server_leto).
ssh root@$LETO_IP 'tar -C /etc/ssh -cf - ssh_host_ed25519_key ssh_host_ed25519_key.pub ssh_host_rsa_key ssh_host_rsa_key.pub' \
  > ~/leto-backup/hostkeys.tar

# Homes and /root as plain files. Includes ~/.config/sops/age/keys.txt
# (admin_igor_leto) and ~/.gnupg (git signing key EA59146CF56DCC27).
rsync -rlptH --info=progress2 --exclude=/igors/ root@$LETO_IP:/home/ ~/leto-backup/home/
rsync -rlptH root@$LETO_IP:/root/ ~/leto-backup/root/
```

Ownership is deliberately not kept: the old system's uids (igor 1001, an
orphaned 1002 on `/home/kaladin`) won't match the
reinstall's, so step 8 sets owners explicitly.

Anything else outside `/home` (`/var/lib/docker`; `/var/lib/flatpak` is
redeclared by `igix.flatpak`) is lost.

### Stage `--extra-files` and verify the identity

```bash
export LETO_EXTRA=$(mktemp -d)
install -d -m755 "$LETO_EXTRA/etc/ssh"
tar -C "$LETO_EXTRA/etc/ssh" -xf ~/leto-backup/hostkeys.tar
chmod 600 "$LETO_EXTRA/etc/ssh/"*_key
chmod 644 "$LETO_EXTRA/etc/ssh/"*_key.pub

nix run nixpkgs#ssh-to-age -- -i "$LETO_EXTRA/etc/ssh/ssh_host_ed25519_key.pub"
```

Must print `age1m6uqxcl2yypnmupg3sd7nqme3kqc027c28e6q9m04uusul2rfa0sefvp0g`
(`server_leto`). If not, stop.

---

## 2. LUKS passphrase

This is what you type at boot when the FIDO2 key is absent, so make it
typeable on the Mac keyboard in the initrd (US layout, no dead keys):

```bash
nix shell nixpkgs#xkcdpass -c xkcdpass -n 6 -d -
sops leto.yaml   # in sops-secrets: add  luks: <passphrase>
```

Nothing on leto references `leto.yaml`. Sops decrypts after the disk is
unlocked, so it can't help leto boot. This copy exists only for this install
and for recovery.

No local key file is needed: nixos-anywhere streams `--disk-encryption-keys`
with `cat > remote < local` (umask 077, into the installer's tmpfs), so a
process substitution works. `printf '%s' "$(...)"` strips any trailing
newline. cryptsetup reads the file byte-for-byte, and a stray `\n` would
become part of the passphrase you then can't type.

---

## 3. Wired link and root SSH [leto]

1. Plug in a **USB** Ethernet adapter. Avoid Thunderbolt Ethernet: after
   kexec the firmware doesn't re-run, so the Thunderbolt tunnel depends on
   Linux bringing it up by itself.
2. **[leto]** confirm it has a DHCP lease: `ip -br a` shows an address on the
   `enp*`/`enx*` interface.
3. Give root boxy's key. Leto's sshd allows root with keys
   (`PermitRootLogin = prohibit-password`), and the kexec installer inherits
   root's `authorized_keys`:

   ```bash
   ssh -t igor@leto 'sudo install -d -m700 /root/.ssh && sudo install -m600 ~/.ssh/authorized_keys /root/.ssh/authorized_keys'
   export LETO_IP=<wired address>
   ssh root@$LETO_IP true
   ```

   Use the wired address, not `leto`, so the session doesn't ride WiFi.

The installer also inherits leto's SSH host keys, so boxy sees the same host
key throughout.

---

## 4. Stage 1 — partition

`kexec,disko` together: `--phases` enables only what it lists, and
`disko` without `kexec` would repartition the disk the running system is on.
Stopping after disko lets the swapfile offset go into the config before
install.

```bash
LETO_LUKS_SRC=path/to/sops-secrets/leto.yaml

nix run github:nix-community/nixos-anywhere -- \
  --phases kexec,disko \
  --flake .#leto \
  --disk-encryption-keys /tmp/leto-luks.key \
    <(printf '%s' "$(sops -d --extract '["luks"]' "$LETO_LUKS_SRC")") \
  root@$LETO_IP
```

`/tmp/leto-luks.key` must match `passwordFile` in `disk.nix`.

If leto doesn't come back on `$LETO_IP` within a few minutes of kexec, power
it off and on: disko hasn't run yet, so it boots the old system unchanged.

---

## 5. Swapfile offset

disko creates `/mnt/swap/swapfile` but never activates it. The offset is fixed
from creation, so read it now:

```bash
ssh -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null root@$LETO_IP '
  btrfs inspect-internal map-swapfile -r /mnt/swap/swapfile
  findmnt -R /mnt -o TARGET,SOURCE,FSTYPE,OPTIONS
  cryptsetup luksDump /dev/disk/by-partlabel/disk-main-root | grep -E "Version|PBKDF|Keyslots" -A1
'
```

Set `resumeOffset = <number>;` in `modules/hosts/leto/disk.nix` (the integer,
not quoted). Flakes only see tracked files, but this file is tracked, so an
uncommitted edit is picked up.

The offset only changes if the swapfile is recreated. Until it's set,
systemd's initrd would still resume via the `HibernateLocation` EFI variable.

**Do not reboot** between stages: stage 2 uses the `/mnt` mounts held by the
installer.

---

## 6. Stage 2 — install + reboot

```bash
nix run github:nix-community/nixos-anywhere -- \
  --phases install,reboot \
  --flake .#leto \
  --extra-files "$LETO_EXTRA" \
  root@$LETO_IP
```

The closure is built on boxy and copied over the wired link into `/mnt/nix/store`.
nixos-anywhere passes `--substitute-on-destination`, so leto fetches what it
can from cache.nixos.org itself.

---

## 7. First boot

1. Plymouth asks for the LUKS passphrase. No FIDO2 slot exists yet, so
   `fido2-device=auto` falls through to the prompt.
2. Log in as igor (password from `igor-pw`).
3. Enroll the security key. The passphrase slot stays as the fallback.

   ```bash
   sudo systemd-cryptenroll --fido2-device=auto /dev/disk/by-partlabel/disk-main-root
   ```

   Add `--fido2-with-client-pin=yes` to require the key's PIN as well as
   touch.

4. Verify:

   ```bash
   ssh-keygen -lf /etc/ssh/ssh_host_ed25519_key.pub      # matches backup
   sudo ls -la /run/secrets /run/secrets-for-users      # igor-pw, kaladin-pw (+ leto-wg-privkey once WireGuard is re-enabled)
   # sudo wg show fidler                                  # handshake with fidler
   swapon --show                                          # /swap/swapfile, 17G
   cat /proc/cmdline | tr ' ' '\n' | grep resume          # resume= and resume_offset=
   sudo compsize /nix                                     # compression ratio
   systemctl --failed
   ```

5. Hibernation test: `systemctl hibernate`, power on, passphrase or key. The
   session should come back.

---

## 8. Restore

One home at a time, with the owner set explicitly:

```bash
for u in igor kaladin; do
  rsync -rlptH --info=progress2 --chown=$u:users ~/leto-backup/home/$u/ root@$LETO_IP:/home/$u/
done
```

`/root` is only kept in the backup; copy back anything you
need by hand. No `ssh-keygen -R` needed: the host key is preserved.

Keep `~/leto-backup/` until 7–8 check out. It's the only copy of the host key.

---

## Recovery

- Install fails before reboot: fix and re-run from step 4. disko wipes and
  reformats, so the passphrase must be passed again.
- Doesn't boot: boot a NixOS USB installer (hold Option at power-on),
  `cryptsetup open /dev/disk/by-partlabel/disk-main-root crypt-root`,
  `mount -o subvol=@ /dev/mapper/crypt-root /mnt` (plus `@nix`, `@home`, ESP
  on `/mnt/boot`), `nixos-enter`.
