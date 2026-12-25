{
  # images/android: the image every rule here runs on. JDK 17 and the Android
  # SDK (no emulator, system images or NDK), plus the shell tools the rule
  # scripts use. A script worker: /worker runs the `worker1` script a rule
  # curries on, as caos' std/bash does.
  #
  # Built against the repository's root flake.lock, bound by .caos-expr.
  description = "caos-android: JDK 17 and the Android SDK, for building Android apps with Gradle";

  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixpkgs-unstable";

  outputs = { self, nixpkgs }:
    let
      system = "x86_64-linux";
      pkgs = import nixpkgs {
        inherit system;
        config = {
          allowUnfree = true;
          android_sdk.accept_license = true;
        };
      };

      # Every platform and build-tools version an app here may name. The SDK
      # is read-only in the image, so Gradle cannot install a missing one: an
      # app whose compileSdk is not listed fails, and the fix is a line here.
      platforms = [ "34" "35" "36" ];
      buildTools = [ "34.0.0" "35.0.0" "36.0.0" ];
      # The aapt2 every build uses (see AAPT2 below): the newest listed.
      aapt2BuildTools = "36.0.0";

      androidComposition = pkgs.androidenv.composeAndroidPackages {
        platformVersions = platforms;
        buildToolsVersions = buildTools;
        includeEmulator = false;
        includeSystemImages = false;
        includeNDK = false;
        cmdLineToolsVersion = "13.0";
      };
      sdkRoot = "${androidComposition.androidsdk}/libexec/android-sdk";

      workerRoot = pkgs.runCommand "caos-android-worker" { } ''
        mkdir -p $out
        install -m 755 ${./worker} $out/worker
      '';
    in
    {
      packages.${system}.caosImage = pkgs.dockerTools.buildLayeredImage {
        name = "caos-android";
        tag = "latest";
        contents = [
          workerRoot
          pkgs.bashInteractive
          pkgs.coreutils
          pkgs.findutils
          pkgs.gnugrep
          pkgs.gnused
          pkgs.gawk
          pkgs.gnutar
          pkgs.gzip
          pkgs.unzip
          pkgs.which
          pkgs.cacert
          pkgs.jdk17
        ];
        config.Env = [
          "PATH=/bin"
          "JAVA_HOME=${pkgs.jdk17.home}"
          "ANDROID_HOME=${sdkRoot}"
          "ANDROID_SDK_ROOT=${sdkRoot}"
          # The aapt2 Gradle downloads from Maven is a generic Linux binary
          # that cannot run here (no /lib64 loader); the rules point the
          # Android Gradle plugin at this one.
          "AAPT2=${sdkRoot}/build-tools/${aapt2BuildTools}/aapt2"
          "SSL_CERT_FILE=${pkgs.cacert}/etc/ssl/certs/ca-bundle.crt"
        ];
      };
    };
}
