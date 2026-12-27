{inputs, ...}: {
  flake.nixosModules.programs-tts = {
    pkgs,
    lib,
    config,
    includedUsers,
    ...
  }: let
    cfg = config.igix.tts;
    wine = cfg.backend == "wine";
    system = pkgs.stdenv.hostPlatform.system;

    # --- neural / voxin: one socket-activated daemon, tts_server.py, per engine ---
    kokoro = pkgs.callPackage ./_kokoro.nix {};
    silero = pkgs.callPackage ./_silero.nix {};
    voxin = pkgs.callPackage ./_voxin.nix {inherit (cfg.voxin) voices;};

    python =
      if cfg.backend == "neural"
      then
        pkgs.python3.withPackages (ps: [
          ps.kokoro
          # misaki's G2P loads this; without it misaki tries to pip-install it at runtime.
          ps.spacy-models.en_core_web_sm
          ps.num2words
        ])
      else pkgs.python3.withPackages (ps: [ps.num2words]);

    voiceArgs =
      lib.concatMapStringsSep " " (name: "--voice ${kokoro.voices.${name}}:${toString cfg.voice.${name}}")
      (lib.attrNames cfg.voice);

    engineArgs =
      if cfg.backend == "neural"
      then "--engine kokoro --config ${kokoro.config} --model ${kokoro.model} ${voiceArgs}${lib.optionalString cfg.russian.enable " --silero-model ${silero.ru} --silero-speaker ${cfg.russian.speaker}"}"
      else "--engine voxin --libvoxin ${voxin}/lib/libvoxin.so.1 --voxin-en ${lib.escapeShellArg cfg.voxin.english}${lib.optionalString (cfg.voxin.russian != null) " --voxin-ru ${lib.escapeShellArg cfg.voxin.russian}"}";

    # nixpkgs' sd_voxin is linked against speechd's build-time shim `libvoxin.so`; point
    # it at the real library instead.
    speechd = config.services.speechd.package;
    sd-voxin = pkgs.runCommand "sd_voxin" {nativeBuildInputs = [pkgs.patchelf];} ''
      cp ${speechd}/libexec/speech-dispatcher-modules/sd_voxin $out
      chmod u+w $out
      patchelf --replace-needed libvoxin.so ${voxin}/lib/libvoxin.so.1 $out
    '';

    tts-daemon = pkgs.writeShellApplication {
      name = "tts";
      text = ''exec ${pkgs.python3}/bin/python3 -I ${./tts_client.py} "$@"'';
    };

    # --- wine: balcon + ZiraPro in a prebuilt 32-bit prefix ---
    tts-inner = pkgs.writeText "tts-inner.sh" (builtins.readFile ./tts.sh);
    tts-wine = pkgs.writeShellApplication {
      name = "tts";
      runtimeInputs =
        [
          cfg.wine-package
          pkgs.python3
          pkgs.util-linux
        ]
        ++ lib.optional cfg.headless pkgs.xvfb-run;
      # balcon needs a display even with `-i`; see `headless`. `-a` picks a free display
      # number so concurrent invocations do not collide.
      text =
        if cfg.headless
        then ''
          exec xvfb-run -a ${pkgs.bash}/bin/bash ${tts-inner} "$@"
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
      else tts-daemon;
    # Stops all speech: every queued and speaking `tts`, and speech-dispatcher's queue.
    tts-stop = pkgs.writeShellApplication {
      name = "tts-stop";
      runtimeInputs = lib.optionals wine [cfg.wine-package pkgs.procps];
      text =
        (
          if wine
          then ''
            # Waiting runs first, or each kill would just release the next in the queue.
            pkill -f -- '${tts-wine}/bin/tts|${tts-inner}' || true
            WINEPREFIX=$HOME/.wine32-tts wineserver -k || true
          ''
          else "${tts-daemon}/bin/tts --stop || true\n"
        )
        + lib.optionalString config.services.speechd.enable "${speechd}/bin/spd-say --cancel || true\n";
    };

    # Voxin.SPEED_CURVE in ./tts_server.py (keep in sync): rate multiplier -> ECI speed unit.
    voxinCurve = [[0 0.5] [10 0.75] [20 1.0] [50 1.75] [80 2.47] [100 2.97] [120 3.49] [140 3.82]];
    voxinUnits = m: let
      at = i: lib.elemAt voxinCurve i;
      i = lib.findFirst (i: m <= lib.elemAt (at (i + 1)) 1) null (lib.range 0 (lib.length voxinCurve - 2));
    in
      if m <= 0.5
      then 0
      else if i == null
      then 140
      else let
        u0 = lib.elemAt (at i) 0;
        r0 = lib.elemAt (at i) 1;
        u1 = lib.elemAt (at (i + 1)) 0;
        r1 = lib.elemAt (at (i + 1)) 1;
      in
        builtins.floor (u0 + (u1 - u0) * (m - r0) / (r1 - r0) + 0.5);
    # speechd's voxin module maps DefaultRate 0..100 linearly onto ECI 20..140 (the voices'
    # default 20 upward) and -100..0 onto 0..20; invert that.
    speechdRate = m: let
      u = voxinUnits m;
    in
      if u >= 20
      then builtins.floor ((u - 20) * 100.0 / 120 + 0.5)
      else u * 5 - 100;

    tts-selection = pkgs.writeShellApplication {
      name = "tts-selection";
      runtimeInputs = [tts pkgs.wl-clipboard];
      text = builtins.readFile ./tts-selection.sh;
    };
    # English only: every language is 1.1 GiB of tessdata against 114 MiB for this.
    tesseract = pkgs.tesseract.override {enableLanguages = ["eng"];};
    ocr = pkgs.writeShellApplication {
      name = "ocr";
      runtimeInputs = [pkgs.imagemagick tesseract];
      text = ''exec ${pkgs.python3}/bin/python3 -I ${./ocr.py} "$@"'';
    };
    tts-screen = pkgs.writeShellApplication {
      name = "tts-screen";
      runtimeInputs = [tts ocr pkgs.kdePackages.spectacle];
      text = builtins.readFile ./tts-screen.sh;
    };
    tts-region = pkgs.writeShellApplication {
      name = "tts-region";
      runtimeInputs = [tts ocr pkgs.kdePackages.spectacle];
      text = builtins.readFile ./tts-region.sh;
    };
    # Hyprland variants: grim and slurp capture through its own screencopy protocol
    # instead of KDE's spectacle.
    tts-screen-hypr = pkgs.writeShellApplication {
      name = "tts-screen-hypr";
      runtimeInputs = [tts ocr pkgs.grim];
      text = builtins.readFile ./tts-screen-hypr.sh;
    };
    tts-region-hypr = pkgs.writeShellApplication {
      name = "tts-region-hypr";
      runtimeInputs = [tts ocr pkgs.grim pkgs.slurp];
      text = builtins.readFile ./tts-region-hypr.sh;
    };
  in {
    options.igix.tts = {
      enable = lib.mkEnableOption "`tts` and its hotkey helpers" // {default = true;};
      backend = lib.mkOption {
        type = lib.types.enum ["wine" "neural" "voxin"];
        default = "voxin";
        description = ''
          What `tts` speaks with.

          - `wine`: balcon + MS ZiraPro in a 32-bit wine prefix. `tts SPEED` is balcon's
            -10..10 rate, default 8. x86_64 only; ~45 s before the first sample when wine
            is cold.
          - `neural`: Kokoro (English) and Silero (Cyrillic runs) in a socket-activated
            user daemon. `tts SPEED` is a multiplier; see `speed`.
          - `voxin`: purchased Cerence Vocalizer voices (see `voxin`) in the same daemon.
            `tts SPEED` is a multiplier; see `speed`. x86_64-linux only.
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
        description = ''
          `neural` and `voxin` backends: default speaking rate multiplier. Overridden
          without a rebuild by `~/.config/tts-speed-factor` (`$XDG_CONFIG_HOME`), a file
          holding one number, reread on every request; `tts SPEED` overrides both per
          call. Under `voxin`, 1 is the voices' natural rate (about 190 wpm for Zoe) and
          anything past about 3.8 is clamped to the engine's maximum.
        '';
      };
      expandDates = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = ''
          `neural` and `voxin` backends: read ISO 8601 dates and timestamps
          (`2026-12-24T09:05:00Z`) as words in the run's language before synthesis.
        '';
      };

      voxin = {
        voices = lib.mkOption {
          type = lib.types.listOf lib.types.package;
          default = with inputs.voxin-voices.packages.${system}; [zoe-ml-premium katya-ml-high];
          defaultText = lib.literalExpression "with inputs.voxin-voices.packages.\${system}; [zoe-ml-premium katya-ml-high]";
          description = ''
            Voxin tarballs to install. The runtime comes from the first; every tarball
            contributes its voice.
          '';
        };
        english = lib.mkOption {
          type = lib.types.str;
          default = "Zoe-Ml";
          description = "Voice for Latin-script runs, by its Voxin name (`voxin-say -L`, case-insensitive).";
        };
        russian = lib.mkOption {
          type = lib.types.nullOr lib.types.str;
          default = "Katya-Ml";
          description = "Voice for Cyrillic runs; null sends them to `english` as well.";
        };
        speechDispatcher = lib.mkOption {
          type = lib.types.bool;
          default = cfg.backend == "voxin";
          defaultText = lib.literalExpression ''config.igix.tts.backend == "voxin"'';
          description = ''
            Make Voxin speech-dispatcher's default output module, so Orca, browsers and
            `spd-say` speak with the installed voices. The module picks a voice by the
            client's requested language (`en` -> Zoe, `ru` -> Katya); unlike `tts` it does
            not switch voices mid-text by script. espeak-ng stays loaded for clients that
            select it. Independent of `backend`.
          '';
        };
        speechDispatcherSpeed = lib.mkOption {
          type = lib.types.nullOr (lib.types.addCheck lib.types.number (s: s > 0 && s <= 10));
          default = cfg.speed;
          defaultText = lib.literalExpression "config.igix.tts.speed";
          description = ''
            Default rate multiplier for speech-dispatcher, on the same scale as `speed`
            (1 = natural, ~3.8 maximum); written as speechd's `DefaultRate`. Clients that
            set a rate of their own override it -- Orca uses its own rate setting. Not
            affected by `~/.config/tts-speed-factor`. null keeps the natural rate.
          '';
        };
      };
    };

    config = lib.mkIf cfg.enable (lib.mkMerge [
      {
        environment.systemPackages =
          [tts tts-stop]
          ++ lib.optionals (!cfg.headless) [
            tts-selection
            tts-screen
            tts-region
            tts-screen-hypr
            tts-region-hypr
            ocr
          ];
      }

      (lib.mkIf wine {
        systemd.services = lib.listToAttrs (map unitFor resolved);
      })

      (lib.mkIf (cfg.backend == "voxin" || cfg.voxin.speechDispatcher) {
        assertions = [
          {
            assertion = system == "x86_64-linux";
            message = "igix.tts: Voxin (backend = \"voxin\" or voxin.speechDispatcher) is packaged for x86_64-linux only";
          }
        ];
        environment.systemPackages = [voxin];
      })

      (lib.mkIf cfg.voxin.speechDispatcher {
        # Setting `config` stops the module linking the package's etc/speech-dispatcher, so
        # module and client configs are referenced from the package by absolute path. Any
        # AddModule disables autodetection: only the modules listed here load.
        services.speechd.config = ''
          LogLevel 3
          LogDir "default"
          # Upstream's 100 is ECI volume 100 under voxin: ~6 dB over the voices' default
          # of 80, which `tts` uses, and it clips. The module maps -100..0 onto ECI 0..90,
          # so -11 is ECI 80.
          DefaultVolume -11
          ${lib.optionalString (cfg.voxin.speechDispatcherSpeed != null) "DefaultRate ${toString (speechdRate cfg.voxin.speechDispatcherSpeed)}"}
          SymbolsPreproc "char"
          SymbolsPreprocFile "gender-neutral.dic"
          SymbolsPreprocFile "font-variants.dic"
          SymbolsPreprocFile "symbols.dic"
          SymbolsPreprocFile "emojis.dic"
          SymbolsPreprocFile "orca.dic"
          SymbolsPreprocFile "orca-chars.dic"
          AddModule "voxin" "${sd-voxin}" "${speechd}/etc/speech-dispatcher/modules/voxin.conf"
          AddModule "espeak-ng" "sd_espeak-ng" "${speechd}/etc/speech-dispatcher/modules/espeak-ng.conf"
          DefaultModule voxin
          Include "${speechd}/etc/speech-dispatcher/clients/*.conf"
        '';
      })

      (lib.mkIf (cfg.backend == "neural") {
        assertions = [
          {
            assertion = cfg.voice != {} && lib.all (n: kokoro.voices ? ${n}) (lib.attrNames cfg.voice);
            message = "igix.tts.voice: every voice needs an entry in modules/tts/_kokoro.nix (have: ${toString (lib.attrNames kokoro.voices)})";
          }
        ];
      })

      (lib.mkIf (!wine) {
        # Socket-activated so the daemon is only resident for users who have spoken since
        # login (~2 GiB RSS under `neural`), and warm for every request after the first.
        systemd.user.sockets.tts = {
          description = "TTS socket";
          wantedBy = ["sockets.target"];
          socketConfig = {
            ListenStream = "%t/tts.sock";
            SocketMode = "0600";
          };
        };
        systemd.user.services.tts = {
          description = "TTS daemon (${cfg.backend})";
          # Every model is a store path; never let huggingface_hub reach the network.
          environment = lib.optionalAttrs (cfg.backend == "neural") {HF_HUB_OFFLINE = "1";};
          # 24 kHz (kokoro) and 22.05 kHz (voxin) are not rates any DAC here clocks, so
          # neither appears in igix.sound.allowedRates and speech cannot trigger a DAC
          # retune -- a retune's suspend/resume ate the opening words under the wine setup.
          serviceConfig = {
            ExecStart = "${python}/bin/python3 -I ${./tts_server.py} ${engineArgs} --speed ${toString cfg.speed} --speed-file %E/tts-speed-factor --${lib.optionalString (!cfg.expandDates) "no-"}expand-dates --pw-cat ${pkgs.pipewire}/bin/pw-cat";
            Restart = "on-failure";
          };
        };
      })
    ]);
  };
}
