{...}: {
  flake.homeModules.gpg = {
    pkgs,
    lib,
    config,
    ...
  }: let
    gitKey = config.userConfig.gitKey or null;
  in {
    # Install gpg via home-manager module
    programs.gpg = {
      enable = true;
      settings = {
        # Otherwise gpg signs with the first secret key in the keyring.
        default-key = lib.mkIf (gitKey != null) "0x${gitKey}";
        personal-cipher-preferences = "AES256";
        personal-digest-preferences = "SHA512";
        personal-compress-preferences = "ZLIB BZIP2 ZIP Uncompressed";
        default-preference-list = "SHA512 AES256 ZLIB BZIP2 ZIP Uncompressed";
        cert-digest-algo = "SHA512";
        s2k-digest-algo = "SHA512";
        s2k-cipher-algo = "AES256";
        charset = "utf-8";
        fixed-list-mode = true;
        no-comments = true;
        no-emit-version = true;
        no-greeting = true;
        keyid-format = "0xlong";
        list-options = "show-uid-validity";
        verify-options = "show-uid-validity";
        with-key-origin = true;
        require-cross-certification = true;
        no-symkey-cache = true;
        use-agent = true;
        throw-keyids = true;
      };
    };

    services.gpg-agent = lib.mkIf (!pkgs.stdenv.hostPlatform.isDarwin) {
      enable = true;
      defaultCacheTtl = 86400;
      maxCacheTtl = 604800;
      defaultCacheTtlSsh = 86400;
      maxCacheTtlSsh = 604800;
      # pinentry.package = lib.mkDefault pkgs.pinentry-gnome3;
      # pinentry.package = lib.mkDefault pkgs.pinentry-qt;
      pinentry.package = pkgs.pinentry-curses;
      extraConfig = ''
        scdaemon-program = "${pkgs.gnupg-pkcs11-scd}/bin/gnupg-pkcs11-scd";
      '';
    };
  };
}
