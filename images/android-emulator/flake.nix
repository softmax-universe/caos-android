{
  # images/android-emulator: the image rules/emulator runs on. The Android
  # emulator with one system image (API 35, google_apis, x86_64), adb, and the
  # JDK that avdmanager needs. A script worker, as images/android: /worker
  # runs the `worker1` script a rule curries on.
  #
  # RESIDENT (caos design/daemons.md): a worker here may stay up between jobs
  # with `caos next`, so one emulator answers every job for its `affinity`.
  #
  # NEEDS KVM. The x86_64 system image does not run without hardware
  # acceleration, so the image asks the runner for /dev/kvm
  # (CAOS_GRANT_DEVICES). The device must be readable and writable by the
  # worker's uid (1000) inside the container.
  #
  # Built against the repository's root flake.lock, bound by .caos-expr.
  description = "caos-android: the Android emulator (API 35 x86_64), resident, for rules/emulator";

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

      # The emulated device's Android. One system image, so an AVD here is
      # always this one; a second would be a second entry and an `api` arg.
      apiLevel = "35";
      # aapt2, to read an APK's package name for `launch`.
      buildTools = "36.0.0";

      androidComposition = pkgs.androidenv.composeAndroidPackages {
        platformVersions = [ apiLevel ];
        buildToolsVersions = [ buildTools ];
        includeEmulator = true;
        includeSystemImages = true;
        systemImageTypes = [ "google_apis" ];
        abiVersions = [ "x86_64" ];
        includeNDK = false;
        cmdLineToolsVersion = "13.0";
      };
      sdkRoot = "${androidComposition.androidsdk}/libexec/android-sdk";

      workerRoot = pkgs.runCommand "caos-android-emulator-worker" { } ''
        mkdir -p $out
        install -m 755 ${./worker} $out/worker
      '';
    in
    {
      packages.${system}.caosImage = pkgs.dockerTools.buildLayeredImage {
        name = "caos-android-emulator";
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
          pkgs.procps
          pkgs.util-linux
          pkgs.which
          # Reads the `steps` arg.
          pkgs.jq
          pkgs.cacert
          pkgs.jdk17_headless
        ];
        config.Env = [
          "PATH=/bin:${sdkRoot}/platform-tools:${sdkRoot}/emulator:${sdkRoot}/cmdline-tools/13.0/bin"
          "JAVA_HOME=${pkgs.jdk17_headless.home}"
          "ANDROID_HOME=${sdkRoot}"
          "ANDROID_SDK_ROOT=${sdkRoot}"
          "ANDROID_API_LEVEL=${apiLevel}"
          "AAPT2=${sdkRoot}/build-tools/${buildTools}/aapt2"
          "SSL_CERT_FILE=${pkgs.cacert}/etc/ssl/certs/ca-bundle.crt"
          # Resident: one process, and so one emulator, per affinity. The cap
          # ends a forgotten device; stopping it early is the `stop` op.
          "CAOS_RESIDENT=1"
          "CAOS_RESIDENT_MAX_SECS=14400"
          "CAOS_RESIDENT_GRACE_SECS=30"
          # Kept this long idle before a waiting job may evict it: a restart
          # costs a boot and a reinstall, about a minute (caos servers that
          # predate this setting ignore it).
          "CAOS_RESIDENT_IDLE_SECS=300"
          # Hardware acceleration for the emulator.
          "CAOS_GRANT_DEVICES=/dev/kvm"
        ];
      };
    };
}
