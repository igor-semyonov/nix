# YOLOv9 COCO-80 ONNX for Frigate's onnx detector; Frigate ships none, and
# upstream's recipe is a Dockerfile around this same export.py.
{
  lib,
  stdenvNoCC,
  fetchFromGitHub,
  fetchurl,
  python3,
  variant ? "s",
  imgSize ? 320,
}: let
  weightHashes = {
    t = "sha256-YeCA6WTmXjK4hEd8XmNExgfH4CED1kZJ3oEO2uuGmAM=";
    s = "sha256-Cb+cpK3vN5RPRAZFW1uBtFHB5nMHkW5HAtpozaTT5G0=";
    m = "sha256-T2Du86ylINSnToDRwkbGsJS6QCKPIr6hPoZM16ScI0k=";
  };

  weights = fetchurl {
    url = "https://github.com/WongKinYiu/yolov9/releases/download/v0.1/yolov9-${variant}-converted.pt";
    hash = weightHashes.${variant};
  };

  python = python3.withPackages (ps:
    with ps; [
      gitpython
      ipython
      matplotlib
      numpy
      onnx
      onnxscript
      opencv4
      packaging
      pandas
      pillow
      psutil
      pyyaml
      requests
      scipy
      seaborn
      torch
      torchvision
      tqdm
    ]);
in
  stdenvNoCC.mkDerivation {
    pname = "yolov9-${variant}-onnx";
    version = "${toString imgSize}";

    src = fetchFromGitHub {
      owner = "WongKinYiu";
      repo = "yolov9";
      rev = "5b1ea9a8b3f0ffe4fe0e203ec6232d788bb3fcff";
      hash = "sha256-DJ2iM+xb00NKaomUcoe7BI/O7mHNu5ARmy/SJYsCEEg=";
    };

    # torch >= 2.6 defaults torch.load to weights_only, which rejects these
    # pickled checkpoints.
    # setuptools >= 81 dropped pkg_resources. check_requirements would pip
    # install missing packages, which the Nix env already provides.
    postPatch = ''
      substituteInPlace models/experimental.py --replace-fail \
        "map_location='cpu')" "map_location='cpu', weights_only=False)"
      substituteInPlace utils/general.py \
        --replace-fail "import pkg_resources as pkg" "from packaging.version import parse as parse_version" \
        --replace-fail "pkg.parse_version(x)" "parse_version(x)"
      sed -i '/^def check_requirements(/a\    return' utils/general.py
    '';

    nativeBuildInputs = [python];

    # --simplify is skipped: onnx-simplifier is not in nixpkgs, and
    # onnxruntime applies the same graph optimisations when it loads the model.
    buildPhase = ''
      runHook preBuild
      export HOME=$TMPDIR MPLCONFIGDIR=$TMPDIR
      cp ${weights} yolov9-${variant}.pt
      python export.py --weights yolov9-${variant}.pt --imgsz ${toString imgSize} --include onnx
      runHook postBuild
    '';

    installPhase = ''
      runHook preInstall
      install -Dm0444 yolov9-${variant}.onnx $out/yolov9-${variant}-${toString imgSize}.onnx
      runHook postInstall
    '';

    meta = {
      description = "YOLOv9-${variant} exported to ONNX at ${toString imgSize}x${toString imgSize}";
      license = lib.licenses.gpl3Only;
    };
  }
