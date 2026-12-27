nproc := `nproc`
actual_hostname := `uname -n`

switch:
    sudo --preserve-env=SSH_AUTH_SOCK nixos-rebuild switch --flake . --cores {{ nproc }} --max-jobs {{ nproc }} --log-format bar-with-logs

test:
    sudo --preserve-env=SSH_AUTH_SOCK nixos-rebuild test --flake . --cores {{ nproc }} --max-jobs {{ nproc }} --log-format bar-with-logs

boot:
    sudo --preserve-env=SSH_AUTH_SOCK nixos-rebuild boot --flake . --cores {{ nproc }} --max-jobs {{ nproc }} --log-format bar-with-logs

build target_hostname=actual_hostname:
    nixos-rebuild build --flake .#{{ target_hostname }} --cores {{ nproc }} --max-jobs {{ nproc }} --log-format bar-with-logs

# eval without building
eval target_hostname=actual_hostname:
    nixos-rebuild dry-build --flake .#{{ target_hostname }} --show-trace

size target_hostname=actual_hostname:
    nix path-info -Sh .#nixosConfigurations.{{ target_hostname }}.config.system.build.toplevel

# repl for a given host or this one of none given
repl target_hostname=actual_hostname:
    nixos-rebuild repl --flake .#{{ target_hostname }}

switch-remote target_hostname target_host:
    nixos-rebuild switch --flake .#{{ target_hostname }} --target-host {{ target_host }} --cores {{ nproc }} --max-jobs {{ nproc }} -L

test-remote target_hostname target_host:
    nixos-rebuild test --flake .#{{ target_hostname }} --target-host {{ target_host }} --cores {{ nproc }} --max-jobs {{ nproc }} --log-format bar-with-logs

# build and switch billy
billy:
    just switch-remote billy root@ssh.nalgor.com

# build and test billy
billy-test:
    just test-remote billy root@ssh.nalgor.com

billy-build:
    just build billy

leto:
    just switch-remote leto root@leto.internal

# build and test leto
leto-test:
    just test-remote leto root@leto.internal

leto-build:
    just build leto

clean:
    nix-collect-garbage -d

home:
    home-manager switch --flake .

home-backup:
    home-manager switch --flake . -b backup

dhome:
    home-manager switch --flake .#kdcadet@vin

d:
    sudo darwin-rebuild switch --flake .#vin

nh:
    nh os switch . --cores {{ nproc }} --max-jobs {{ nproc }}

nh-home:
    nh home switch . --cores {{ nproc }} --max-jobs {{ nproc }}

# Hyprland nested in the current session, live-reloading the working tree's config
hypr target_hostname=actual_hostname:
    nix run .#hyprland-{{ target_hostname }} -- modules/homeModules/hyprland
