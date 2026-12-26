# Minimal opt-in Android SDK/NDK shell for building ~/manoula on Android.
# Keeps all host configuration.nix closures untouched.
#
#   nix-shell ~/base-nix/shells/android/shell.nix
#   nix-shell ~/base-nix/shells/android/shell.nix --run 'cd ~/manoula && ./build_android.sh'
{ pkgs ? import <nixpkgs> {
    config = {
      allowUnfree = true;
      android_sdk.accept_license = true;
    };
  }
}:

let
  androidComposition = pkgs.androidenv.composeAndroidPackages {
    buildToolsVersions = [ "34.0.0" ];
    platformVersions = [ "34" ];
    includeNDK = true;
    ndkVersions = [ "27.0.12077973" ];
    abiVersions = [ "arm64-v8a" ];
  };
  androidSdk = androidComposition.androidsdk;
  isAarch64 = pkgs.stdenv.hostPlatform.isAarch64;
  qemuX64Env = pkgs.lib.optionalAttrs isAarch64 {
    x86_64Libc = pkgs.pkgsCross.gnu64.stdenv.cc.libc;
    x86_64Libgcc = pkgs.pkgsCross.gnu64.stdenv.cc.cc.lib;
  };
in
pkgs.mkShell {
  name = "manoula-android";

  buildInputs = with pkgs; [
    odin
    llvmPackages.clang-unwrapped
    llvmPackages.llvm
    lld
    jdk17
    android-tools
    androidSdk
    curl
    gnutar
    gzip
    zip
    unzip
  ] ++ pkgs.lib.optionals isAarch64 [ pkgs.qemu-user ];

  shellHook = ''
    export ANDROID_HOME="${androidSdk}/libexec/android-sdk"
    export ANDROID_SDK_ROOT="$ANDROID_HOME"
    export ANDROID_NDK_HOME="$ANDROID_HOME/ndk-bundle"
    export ANDROID_NDK_ROOT="$ANDROID_NDK_HOME"
    export ODIN_ANDROID_NDK="$ANDROID_NDK_HOME"
    ${pkgs.lib.optionalString isAarch64 ''
      export QEMU_X86_64_LIBC="${qemuX64Env.x86_64Libc}"
      export QEMU_X86_64_LIBGCC="${qemuX64Env.x86_64Libgcc}"
    ''}
    echo "manoula-android shell"
    echo "  odin:             $(odin version)"
    echo "  ANDROID_HOME:     $ANDROID_HOME"
    echo "  ANDROID_NDK_HOME: $ANDROID_NDK_HOME"
  '';
}
