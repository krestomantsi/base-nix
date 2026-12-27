# Odin + Rust + Python (uv) dev shell — plain nix-shell.
#
#   nix-shell ~/base-nix/shells/dev/shell.nix
#   # or copy/symlink it into a project:
#   ln -s ~/base-nix/shells/dev/shell.nix ~/myproject/shell.nix && cd ~/myproject && nix-shell
#
# One shell with all three toolchains, so a repo that mixes Odin (with an
# editor LSP), Rust and a uv-managed Python side just works:
#
#   odin / ols              -> compiler + language server from nixpkgs
#   rustup                  -> cargo/rustc; install the toolchain once:
#                              rustup toolchain install stable
#                              rustup default stable
#                              rustup component add rust-analyzer clippy rustfmt
#   uv / python312          -> `uv sync`, `uv run ...`; uv's downloaded CPython
#                              works because the host enables programs.nix-ld
#
# Editor/multiplexer: nvim (with nvim-treesitter -> tree-sitter CLI) is in the
# shell, so `nvim` inside Zellij uses the same version as the system one.
#
# Toolchain versions come from <nixpkgs> (your channel, or the host's pinned
# nixpkgs when you run this on the Framework host). Use `--pure` if you want
# the shell to fully own the environment.

{ pkgs ? import <nixpkgs> { } }:

let
  odinSystemRaylib = import ../common/odin-system-raylib.nix { inherit pkgs; };
  isX86_64 = pkgs.stdenv.hostPlatform.isx86_64;
  androidPkgs = import pkgs.path {
    system = pkgs.stdenv.hostPlatform.system;
    config = {
      allowUnfree = true;
      android_sdk.accept_license = true;
    };
  };
  androidSdk =
    if isX86_64 then
      (androidPkgs.androidenv.composeAndroidPackages {
        buildToolsVersions = [ "34.0.0" ];
        platformVersions = [ "34" ];
        includeNDK = true;
        ndkVersions = [ "27.0.12077973" ];
        abiVersions = [ "arm64-v8a" ];
      }).androidsdk
    else
      null;
  androidHome = if isX86_64 then "${androidSdk}/libexec/android-sdk" else null;
  androidNdkHome = if isX86_64 then "${androidHome}/ndk-bundle" else null;
in
pkgs.mkShell ({
  name = "odin-rust-uv";

  nativeBuildInputs = with pkgs; [
    pkg-config
    gcc
    binutils
    gnumake
    cmake
  ];

  buildInputs = (with pkgs; [
    # ---- odin ----
    odinSystemRaylib
    ols
    emscripten
    just

    # ---- rust ----
    rustup

    # ---- python / uv ----
    uv
    python312

    # ---- nvim + multiplexer tooling ----
    neovim
    tree-sitter
    ripgrep
    fd
    fzf

    # ---- things the three toolchains link against ----
    openssl
    zlib
    sqlite
    curl
    raylib # vendored odin packages (vendor:raylib)
    (pkgs.callPackage ../common/raygui.nix { }) # system:raygui (not header-only)
    libGL
    libx11
    libxrandr
    libxi
    libxcursor
    libxinerama
    wayland
    libxkbcommon
    vulkan-loader
  ]) ++ pkgs.lib.optionals isX86_64 (with pkgs; [
    # ---- android (x86_64 hosts only; keeps Pi closure untouched) ----
    jdk17
    android-tools
    androidSdk
    zip
    unzip
  ]);

  shellHook = ''
    export __ETC_PROFILE_DONE=1
    export __NIXOS_SET_ENVIRONMENT_DONE=1
    export CARGO_HOME="''${CARGO_HOME:-$HOME/.cargo}"
    export RUSTUP_HOME="''${RUSTUP_HOME:-$HOME/.rustup}"
    ${pkgs.lib.optionalString isX86_64 ''
      export ANDROID_HOME="${androidHome}"
      export ANDROID_SDK_ROOT="${androidHome}"
      export ANDROID_NDK_HOME="${androidNdkHome}"
      export ANDROID_NDK_ROOT="${androidNdkHome}"
      export ODIN_ANDROID_NDK="${androidNdkHome}"
    ''}
    # raylib in nixpkgs is X11-only (runs through XWayland); winit/egui dlopen Wayland, xkbcommon, GL, Vulkan, and X11 helpers.
    export LD_LIBRARY_PATH="${pkgs.lib.makeLibraryPath [
      pkgs.stdenv.cc.cc.lib
      pkgs.zlib
      pkgs.libGL
      pkgs.wayland
      pkgs.libxkbcommon
      pkgs.vulkan-loader
      pkgs.libx11
      pkgs.libxcursor
      pkgs.libxrandr
      pkgs.libxi
    ]}:''${LD_LIBRARY_PATH:-}"

    echo "odin-rust-uv shell"
    echo "  odin:  $(odin version)"
    echo "  ols:   ${pkgs.ols.version}"
    echo "  uv:    $(uv --version)"
    toolchain="$(rustup toolchain list 2>/dev/null | grep -v 'no installed toolchains' | head -1)"
    if [ -z "$toolchain" ]; then
      echo "  rust:  no toolchain yet -> rustup toolchain install stable && rustup default stable"
    else
      echo "  rust:  $toolchain"
    fi
  '';
} // pkgs.lib.optionalAttrs isX86_64 {
  ANDROID_HOME = androidHome;
  ANDROID_SDK_ROOT = androidHome;
  ANDROID_NDK_HOME = androidNdkHome;
  ANDROID_NDK_ROOT = androidNdkHome;
  ODIN_ANDROID_NDK = androidNdkHome;
})
