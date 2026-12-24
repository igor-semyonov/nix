{fetchurl}: let
  # Pinned so the hashes stay valid; HF `main` moves.
  rev = "f3ff3571791e39611d31c381e3a41a3af07b4987";
  fetch = file: hash:
    fetchurl {
      url = "https://huggingface.co/hexgrad/Kokoro-82M/resolve/${rev}/${file}";
      inherit hash;
    };
in {
  config = fetch "config.json" "sha256-WrsB4kA7ByvwPQT94WBEPiCdeg2tSaQjvhUZa5tDwX8=";
  model = fetch "kokoro-v1_0.pth" "sha256-SW26EY0aWPXz2y78iNvcIW4Eg/yJ/m5H7h8sU/GK0eQ=";
  # Add an entry here before naming a voice in `igix.tts.voice`.
  voices = {
    af_heart = fetch "voices/af_heart.pt" "sha256-CrVwm4/6sZv9hJzRHZj3W2CvdzMlOtDWexI4KhAstP8=";
    af_bella = fetch "voices/af_bella.pt" "sha256-jLZOAvzI3gMnqOE4F+ScdslF7PAFLOrJfTCBSA6OSNY=";
  };
}
