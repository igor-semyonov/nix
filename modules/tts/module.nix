{
  flake.nixosModules.programs-tts = {
    pkgs,
    lib,
    config,
    includedUsers,
    ...
  }: let
    cfg = config.igix.tts;
    wine = cfg.backend == "wine";

    # --- neural: Kokoro (+ Silero for Cyrillic) behind a socket-activated daemon ---
    kokoro = pkgs.callPackage ./_kokoro.nix {};
    silero = pkgs.callPackage ./_silero.nix {};

    python = pkgs.python3.withPackages (ps: [
      ps.kokoro
      # misaki's G2P loads this; without it misaki tries to pip-install it at runtime.
      ps.spacy-models.en_core_web_sm
      ps.num2words
    ]);

    voiceArgs =
      lib.concatMapStringsSep " " (name: "--voice ${kokoro.voices.${name}}:${toString cfg.voice.${name}}")
      (lib.attrNames cfg.voice);

    tts-neural = pkgs.writeShellApplication {
      name = "tts";
      text = ''exec ${pkgs.python3}/bin/python3 -I ${./tts_client.py} "$@"'';
    };

    # --- wine: balcon + ZiraPro in a prebuilt 32-bit prefix ---
    tts-wine = pkgs.writeShellApplication {
      name = "tts";
      runtimeInputs =
        [
          cfg.wine-package
          pkgs.python314
          pkgs.util-linux
        ]
        ++ lib.optional cfg.headless pkgs.xvfb-run;
      # balcon needs a display even with `-i`; see `headless`. `-a` picks a free display
      # number so concurrent invocations do not collide.
      text =
        if cfg.headless
        then ''
          exec xvfb-run -a ${pkgs.bash}/bin/bash ${pkgs.writeText "tts-inner.sh" (builtins.readFile ./tts.sh)} "$@"
        ''
        else builtins.readFile ./tts.sh;
    };

    # The ~685 MiB prefix. A fixed-output derivation so it is fetched only when something
    # references it -- see ./_wine-tts.nix for why it is not `inputs.self.lfs = true`.
    wine-tts = pkgs.callPackage ./_wine-tts.nix {};

    # cfg.users holds KEYS from modules/users.nix, not usernames -- `igor-headless` is a
    # key whose account is `igor`, so the account and home come from `.name`. Keys with no
    # user are skipped rather than generating a unit for a nonexistent account.
    resolved =
      lib.filter (u: u != null)
      (map (
          key: let
            u = config.users.users.${key} or null;
          in
            if u == null
            then null
            else {
              inherit key;
              name = u.name or key;
              home = u.home or "/home/${u.name or key}";
            }
        )
        cfg.users);

    # One oneshot per user rather than a template: the skip condition needs that user's own
    # home path, which a template cannot carry as a per-instance ConditionPathExists.
    unitFor = u: {
      name = "tts-wine-prefix-${u.name}";
      value = {
        description = "Unpack the tts wine prefix for ${u.name}";
        wantedBy = ["multi-user.target"];
        after = ["systemd-user-sessions.service"];
        unitConfig.ConditionPathExists = "!${u.home}/.wine32-tts";
        serviceConfig = {
          Type = "oneshot";
          RemainAfterExit = true;
          User = u.name;
          # ~685 MiB of zip; the 90 s default is not enough on a slow disk.
          TimeoutStartSec = "10min";
        };
        script = ''
          set -euo pipefail
          ${pkgs.unzip}/bin/unzip -q ${wine-tts}/assets/wine-tts.zip -d ${u.home}
          echo "tts: unpacked the wine prefix into ${u.home}/.wine32-tts"
        '';
      };
    };

    tts =
      if wine
      then tts-wine
      else tts-neural;
    tts-selection = pkgs.writeShellApplication {
      name = "tts-selection";
      runtimeInputs = [tts pkgs.wl-clipboard];
      text = builtins.readFile ./tts-selection.sh;
    };
    tts-screen = pkgs.writeShellApplication {
      name = "tts-screen";
      runtimeInputs = [tts pkgs.kdePackages.spectacle pkgs.tesseract];
      text = builtins.readFile ./tts-screen.sh;
    };
    tts-region = pkgs.writeShellApplication {
      name = "tts-region";
      runtimeInputs = [tts pkgs.kdePackages.spectacle pkgs.tesseract];
      text = builtins.readFile ./tts-region.sh;
    };
  in {
    options.igix.tts = {
      enable = lib.mkEnableOption "Enable TTS" // {default = true;};
      backend = lib.mkOption {
        type = lib.types.enum ["wine" "neural"];
        default = "wine";
        description = ''
          What `tts` speaks with.

          - `wine`: balcon + MS ZiraPro in a 32-bit wine prefix. `tts SPEED` is balcon's
            -10..10 rate, default 8. x86_64 only; ~45 s before the first sample when wine
            is cold.
          - `neural`: Kokoro (English) and Silero (Cyrillic runs) in a socket-activated
            user daemon. `tts SPEED` is a multiplier; see `speed`.
        '';
      };
      headless = lib.mkOption {
        type = lib.types.bool;
        default = false;
        description = ''
          This host has no graphical session. Omits tts-selection, tts-screen and
          tts-region, which need wl-clipboard, spectacle and tesseract.

          Under the `wine` backend this also wraps `tts` in `xvfb-run`: balcon needs a
          display even in `-i` mode, and without one wine never opens an audio device yet
          still exits 0, so nothing plays and nothing reports it.
        '';
      };

      users = lib.mkOption {
        type = lib.types.listOf lib.types.str;
        default = includedUsers;
        defaultText = lib.literalExpression "includedUsers";
        description = ''
          `wine` backend: users to unpack the wine prefix for, as KEYS from
          modules/users.nix (the `includedUsers` namespace), not usernames. Set to `[]` to
          install the scripts without unpacking a prefix for anyone.
        '';
      };
      wine-package = lib.mkOption {
        type = lib.types.package;
        default = pkgs.stable.wine-staging or pkgs.wine-staging;
        defaultText = lib.literalExpression "pkgs.stable.wine-staging or pkgs.wine-staging";
        description = ''
          `wine` backend: the 32-bit wine the voices run under. Prefers `pkgs.stable` --
          wine-staging regressions on unstable have broken the voices before -- with a
          fallback because `pkgs.stable` only exists under this flake's overlay.
        '';
      };

      voice = lib.mkOption {
        type = lib.types.attrsOf (lib.types.addCheck lib.types.number (w: w > 0));
        default = {
          af_heart = 0.8;
          af_bella = 0.2;
        };
        description = ''
          `neural` backend: Kokoro voices to blend, with relative weights. The style vectors
          are averaged once at startup, so a blend costs nothing per utterance. Each name
          must have a pinned fetch in ./_kokoro.nix.
        '';
      };
      russian = {
        enable = lib.mkEnableOption "Silero for Cyrillic runs under the `neural` backend; Kokoro has no Russian voices" // {default = true;};
        speaker = lib.mkOption {
          type = lib.types.enum ["aidar" "baya" "kseniya" "xenia" "eugene"];
          default = "xenia";
          description = ''
            Silero v5.6 Russian speaker. The model is CC BY-NC 4.0: personal use only.
          '';
        };
      };
      speed = lib.mkOption {
        type = lib.types.addCheck lib.types.number (s: s > 0 && s <= 10);
        default = 2.25;
        description = "`neural` backend: default speaking rate multiplier; `tts SPEED` overrides it per call.";
      };
    };

    config = lib.mkIf cfg.enable (lib.mkMerge [
      {
        environment.systemPackages =
          [tts]
          ++ lib.optionals (!cfg.headless) [
            tts-selection
            tts-screen
            tts-region
          ];
      }

      (lib.mkIf wine {
        systemd.services = lib.listToAttrs (map unitFor resolved);
      })

      (lib.mkIf (!wine) {
        assertions = [
          {
            assertion = cfg.voice != {} && lib.all (n: kokoro.voices ? ${n}) (lib.attrNames cfg.voice);
            message = "igix.tts.voice: every voice needs an entry in modules/tts/_kokoro.nix (have: ${toString (lib.attrNames kokoro.voices)})";
          }
        ];

        # Socket-activated so the daemon (~2 GiB RSS) is only resident for users who have spoken
        # since login, and warm for every request after the first.
        systemd.user.sockets.tts = {
          description = "Kokoro TTS socket";
          wantedBy = ["sockets.target"];
          socketConfig = {
            ListenStream = "%t/tts.sock";
            SocketMode = "0600";
          };
        };
        systemd.user.services.tts = {
          description = "Kokoro TTS daemon";
          environment.HF_HUB_OFFLINE = "1";
          # The 24 kHz output is not a rate any DAC here clocks, so it never appears in
          # igix.sound.allowedRates and speech cannot trigger a DAC retune -- a retune's
          # suspend/resume ate the opening words under the wine setup.
          serviceConfig = {
            ExecStart = "${python}/bin/python3 -I ${./tts_server.py} --config ${kokoro.config} --model ${kokoro.model} ${voiceArgs} --speed ${toString cfg.speed} --pw-cat ${pkgs.pipewire}/bin/pw-cat${lib.optionalString cfg.russian.enable " --silero-model ${silero.ru} --silero-speaker ${cfg.russian.speaker}"}";
            Restart = "on-failure";
          };
        };
      })
    ]);
  };
}
