{
  lib,
  stdenv,
  autoPatchelfHook,
  # Purchased voice tarballs (voxin-voices' packages). Every one ships the same runtime,
  # which is taken from the first; each contributes its own voice data.
  voices,
}:
stdenv.mkDerivation {
  pname = "voxin";
  version = "3.4";

  srcs = voices;
  dontUnpack = true;

  nativeBuildInputs = [autoPatchelfHook];
  # voxind-nve links libstdc++/libgcc_s.
  buildInputs = [stdenv.cc.cc.lib];

  installPhase = ''
    runHook preInstall

    mkdir -p work $out
    for v in $srcs; do tar -xzf "$v" -C work; done
    all=(work/voxin-3.4/*/packages/all)

    # libvoxin locates voxind-nve and the nve data relative to its own mapped path, so the
    # tarballs' opt/oralux tree is kept as is under $out.
    for p in rfs_3.4.x86_64.txz rfs_3.4.all.txz voxind-nve_1.6.3.x86_64.txz voxin-nve-all_23.03.0-1.txz; do
      tar -xf "''${all[0]}/$p" -C $out
    done
    for d in "''${all[@]}"; do
      for p in "$d"/voxin-ve-*.txz; do tar -xf "$p" -C $out; done
    done

    # rfs32 is the 32-bit root for IBM TTS (Eloquence), which none of these voices use.
    rm -rf $out/opt/oralux/voxin/rfs32
    chmod -R u+w $out

    mkdir -p $out/bin $out/lib
    ln -s ../opt/oralux/voxin/bin/voxin-say $out/bin/voxin-say
    ln -s ../opt/oralux/voxin/lib/libvoxin.so.1 $out/lib/libvoxin.so.1

    runHook postInstall
  '';

  preFixup = ''
    addAutoPatchelfSearchPath $out/opt/oralux/voxin/lib
  '';
  # Stripping would touch the vendor's binaries for no gain.
  dontStrip = true;

  meta = {
    description = "Voxin: Cerence Vocalizer Embedded voices with libvoxin and voxin-say";
    homepage = "https://voxin.oralux.net/";
    license = lib.licenses.unfree;
    platforms = ["x86_64-linux"];
    sourceProvenance = [lib.sourceTypes.binaryNativeCode];
  };
}
