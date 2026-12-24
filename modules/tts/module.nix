{
  flake.nixosModules.programs-tts = {
    pkgs,
    lib,
    config,
    ...
  }: let
    cfg = config.igix.tts;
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

    tts = pkgs.writeShellApplication {
      name = "tts";
      text = ''exec ${pkgs.python3}/bin/python3 -I ${./tts_client.py} "$@"'';
    };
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
      headless = lib.mkOption {
        type = lib.types.bool;
        default = false;
        description = ''
          This host has no graphical session. Omits tts-selection, tts-screen and
          tts-region, which need wl-clipboard, spectacle and tesseract.
        '';
      };
      voice = lib.mkOption {
        type = lib.types.attrsOf (lib.types.addCheck lib.types.number (w: w > 0));
        default = {
          af_heart = 0.8;
          af_bella = 0.2;
        };
        description = ''
          Kokoro voices to blend, with relative weights. The style vectors are averaged
          once at startup, so a blend costs nothing per utterance. Each name must have
          a pinned fetch in ./_kokoro.nix.
        '';
      };
      russian = {
        enable = lib.mkEnableOption "Silero for Cyrillic runs; Kokoro has no Russian voices" // {default = true;};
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
        description = "Default speaking rate multiplier; `tts SPEED` overrides it per call.";
      };
    };

    config = lib.mkIf cfg.enable {
      assertions = [
        {
          assertion = cfg.voice != {} && lib.all (n: kokoro.voices ? ${n}) (lib.attrNames cfg.voice);
          message = "igix.tts.voice: every voice needs an entry in modules/tts/_kokoro.nix (have: ${toString (lib.attrNames kokoro.voices)})";
        }
      ];

      environment.systemPackages =
        [tts]
        ++ lib.optionals (!cfg.headless) [
          tts-selection
          tts-screen
          tts-region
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
        # suspend/resume ate the opening words under the old setup.
        serviceConfig = {
          ExecStart = "${python}/bin/python3 -I ${./tts_server.py} --config ${kokoro.config} --model ${kokoro.model} ${voiceArgs} --speed ${toString cfg.speed} --pw-cat ${pkgs.pipewire}/bin/pw-cat${lib.optionalString cfg.russian.enable " --silero-model ${silero.ru} --silero-speaker ${cfg.russian.speaker}"}";
          Restart = "on-failure";
        };
      };
    };
  };
}
