# Shared interactive tooling for the Framework and laptop.
{ pkgs, lib, ... }:
let
  # NixOS's zoxide module has no Nushell integration. Vendor autoload runs
  # after the user's config.nu without replacing their existing configuration.
  zoxideNu = pkgs.runCommand "zoxide-nushell-autoload" { } ''
    mkdir -p "$out/share/nushell/vendor/autoload"
    ${lib.getExe pkgs.zoxide} init nushell > "$out/share/nushell/vendor/autoload/zoxide.nu"
  '';

  # Precompute the full compiler, linker, pkg-config and tool environment from
  # shells/dev/shell.nix (odin, ols, just, rustup/cargo, uv, gcc, binutils,
  # raylib, raygui, curl, sqlite, openssl, etc.) at NixOS build time so Zellij
  # terminals/panes launch without running `nix-shell` every time, and VS Code,
  # its extensions, integrated terminals and tasks share the exact same env
  # without running Electron inside a transient `nix-shell` TMPDIR.
  devShellDrv = import ../../shells/dev/shell.nix { inherit pkgs; };

  devShellEnvDir = pkgs.runCommand "dev-shell-env" {
    inherit (devShellDrv) nativeBuildInputs buildInputs;
    inherit (devShellDrv) ANDROID_HOME ANDROID_SDK_ROOT ANDROID_NDK_HOME ANDROID_NDK_ROOT ODIN_ANDROID_NDK;
  } ''
    mkdir -p "$out"

    cleanPath=""
    IFS=: read -ra dirs <<< "${pkgs.bashInteractive}/bin:$PATH"
    for d in "''${dirs[@]}"; do
      [[ -z "$d" || "$d" == "${pkgs.bashNonInteractive}/bin" ]] && continue
      case ":$cleanPath:" in
        *":$d:"*) ;;
        *) cleanPath="''${cleanPath:+$cleanPath:}$d" ;;
      esac
    done

    cleanLdFlags="''${NIX_LDFLAGS#-rpath $out/lib }"
    cleanLdFlags="''${cleanLdFlags#-rpath $out/lib}"
    # The Copilot agent runtime dlopens OpenSSL for its TLS/proxy handling;
    # winit/egui/wgpu dlopen Wayland, xkbcommon, GL, Vulkan, and X11 helpers.
    devLibPath="${lib.makeLibraryPath [
      pkgs.stdenv.cc.cc.lib
      pkgs.zlib
      pkgs.openssl
      pkgs.libGL
      pkgs.wayland
      pkgs.libxkbcommon
      pkgs.vulkan-loader
      pkgs.libx11
      pkgs.libxcursor
      pkgs.libxrandr
      pkgs.libxi
    ]}"

    {
      echo "export __ETC_PROFILE_DONE=1"
      echo "export __NIXOS_SET_ENVIRONMENT_DONE=1"
      echo "export IN_NIX_SHELL=impure"
      printf 'devShellPath=%q\n' "$cleanPath"
      echo 'case ":''${PATH:-}:" in'
      echo '  *":$devShellPath:"*) ;;'
      echo '  *) export PATH="$devShellPath''${PATH:+:$PATH}" ;;'
      echo 'esac'
      echo 'unset devShellPath'
      for var in \
        AR AS CC CXX LD NM OBJCOPY OBJDUMP RANLIB READELF SIZE STRINGS STRIP \
        PKG_CONFIG PKG_CONFIG_PATH \
        ANDROID_HOME ANDROID_SDK_ROOT ANDROID_NDK_HOME ANDROID_NDK_ROOT ODIN_ANDROID_NDK \
        CMAKE_INCLUDE_PATH CMAKE_LIBRARY_PATH NIXPKGS_CMAKE_PREFIX_PATH \
        NIX_CC NIX_BINTOOLS NIX_CFLAGS_COMPILE \
        "''${!NIX_CC_WRAPPER_TARGET_HOST_@}" \
        "''${!NIX_BINTOOLS_WRAPPER_TARGET_HOST_@}" \
        "''${!NIX_PKG_CONFIG_WRAPPER_TARGET_HOST_@}"; do
        if [[ -n "''${!var:-}" ]]; then
          printf "export %s=%q\n" "$var" "''${!var}"
        fi
      done
      printf "export NIX_LDFLAGS=%q\n" "$cleanLdFlags"
      echo 'export CARGO_HOME="''${CARGO_HOME:-$HOME/.cargo}"'
      echo 'export RUSTUP_HOME="''${RUSTUP_HOME:-$HOME/.rustup}"'
      printf 'devLibPath=%q\n' "$devLibPath"
      echo 'case ":''${LD_LIBRARY_PATH:-}:" in'
      echo '  *":$devLibPath:"*) ;;'
      echo '  *) export LD_LIBRARY_PATH="$devLibPath''${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}" ;;'
      echo 'esac'
      echo 'unset devLibPath'
    } > "$out/dev-shell-env.sh"

    DEV_SHELL_PATH="$cleanPath" \
    DEV_SHELL_LD_LIBRARY_PATH="$devLibPath" \
    DEV_SHELL_NIX_LDFLAGS="$cleanLdFlags" \
    ${pkgs.python3}/bin/python3 -c '
import json, os, sys

vars_dict = {
    "__ETC_PROFILE_DONE": "1",
    "__NIXOS_SET_ENVIRONMENT_DONE": "1",
    "IN_NIX_SHELL": "impure",
    "NIX_LDFLAGS": os.environ["DEV_SHELL_NIX_LDFLAGS"],
}
for name in sys.argv[1:]:
    val = os.environ.get(name)
    if val:
        vars_dict[name] = val

data = {
    "vars": vars_dict,
    "path": [p for p in os.environ["DEV_SHELL_PATH"].split(":") if p],
    "ld_library_path": [p for p in os.environ["DEV_SHELL_LD_LIBRARY_PATH"].split(":") if p],
}
with open(os.path.join(os.environ["out"], "dev-shell-env.json"), "w") as f:
    json.dump(data, f, indent=2)
    f.write("\n")
' \
      AR AS CC CXX LD NM OBJCOPY OBJDUMP RANLIB READELF SIZE STRINGS STRIP \
      PKG_CONFIG PKG_CONFIG_PATH \
      ANDROID_HOME ANDROID_SDK_ROOT ANDROID_NDK_HOME ANDROID_NDK_ROOT ODIN_ANDROID_NDK \
      CMAKE_INCLUDE_PATH CMAKE_LIBRARY_PATH NIXPKGS_CMAKE_PREFIX_PATH \
      NIX_CC NIX_BINTOOLS NIX_CFLAGS_COMPILE \
      "''${!NIX_CC_WRAPPER_TARGET_HOST_@}" \
      "''${!NIX_BINTOOLS_WRAPPER_TARGET_HOST_@}" \
      "''${!NIX_PKG_CONFIG_WRAPPER_TARGET_HOST_@}"
  '';

  devShellEnv = "${devShellEnvDir}/dev-shell-env.sh";
  devShellEnvJson = "${devShellEnvDir}/dev-shell-env.json";

  # Refresh dev-shell environment in new Nushell panes inside Zellij after
  # NixOS rebuilds without overriding Zellij's default_shell with an ephemeral
  # /nix/store wrapper script (which breaks session serialization/resurrection).
  devShellNu = pkgs.runCommand "dev-shell-nushell-autoload" { } ''
    mkdir -p "$out/share/nushell/vendor/autoload"
    cat > "$out/share/nushell/vendor/autoload/dev-shell-env.nu" <<'EOF'
if (("ZELLIJ" in $env) or ("HERDR_PANE_ID" in $env)) and ("/etc/dev-shell-env.json" | path exists) {
  let dev = (open /etc/dev-shell-env.json)
  load-env $dev.vars
  if ("CARGO_HOME" not-in $env) {
    $env.CARGO_HOME = ($env.HOME | path join ".cargo")
  }
  if ("RUSTUP_HOME" not-in $env) {
    $env.RUSTUP_HOME = ($env.HOME | path join ".rustup")
  }
  let cur_path = ($env.PATH? | default [])
  let missing_path = ($dev.path | where {|p| $p not-in $cur_path })
  if not ($missing_path | is-empty) {
    $env.PATH = ($missing_path | append $cur_path)
  }
  let cur_ld = ($env.LD_LIBRARY_PATH? | default "" | split row ":" | where {|p| not ($p | is-empty) })
  let missing_ld = ($dev.ld_library_path | where {|p| $p not-in $cur_ld })
  if not ($missing_ld | is-empty) {
    $env.LD_LIBRARY_PATH = ($missing_ld | append $cur_ld | str join ":")
  }
}
EOF
  '';

  # Source the precomputed dev-shell environment once before exec'ing Zellij so
  # the server, new panes, and resurrected panes inherit it while keeping
  # Zellij's configured default_shell ("nu") intact for clean session resurrection.
  zellijLauncher = pkgs.writeShellScript "zellij-dev-launcher" ''
    if [[ -r /etc/dev-shell-env.sh ]]; then
      source /etc/dev-shell-env.sh
    else
      source ${devShellEnv}
    fi
    cache_dir="''${XDG_CACHE_HOME:-$HOME/.cache}/zellij"
    marker="$cache_dir/.nix-zellij-path"
    if [[ ! -f "$marker" || "$(cat "$marker" 2>/dev/null)" != "${pkgs.zellij}" ]]; then
      rm -rf "$cache_dir"/*/session_info
      mkdir -p "$cache_dir"
      printf '%s\n' "${pkgs.zellij}" > "$marker"
    fi
    exec ${pkgs.zellij}/bin/zellij "$@"
  '';

  zellijApp = pkgs.symlinkJoin {
    name = "zellij-dev";
    paths = [ pkgs.zellij ];
    nativeBuildInputs = [ pkgs.makeWrapper ];
    postBuild = ''
      rm -f "$out/bin/zellij" "$out/bin/zellij-terminal"
      makeWrapper ${zellijLauncher} "$out/bin/zellij"
      makeWrapper ${zellijLauncher} "$out/bin/zellij-terminal" --add-flags "terminal"
    '';
  };

  herdrLauncher = pkgs.writeShellScript "herdr-dev-launcher" ''
    if [[ -r /etc/dev-shell-env.sh ]]; then
      source /etc/dev-shell-env.sh
    else
      source ${devShellEnv}
    fi
    exec ${pkgs.herdr}/bin/herdr "$@"
  '';

  herdrApp = pkgs.symlinkJoin {
    name = "herdr-dev";
    paths = [ pkgs.herdr ];
    nativeBuildInputs = [ pkgs.makeWrapper ];
    postBuild = ''
      rm -f "$out/bin/herdr"
      makeWrapper ${herdrLauncher} "$out/bin/herdr"
    '';
  };

  vscodeDev = pkgs.symlinkJoin {
    name = "vscode-dev";
    paths = [ pkgs.vscode ];
    nativeBuildInputs = [ pkgs.makeWrapper ];
    postBuild = ''
      wrapProgram "$out/bin/code" \
        --run "if [[ -r /etc/dev-shell-env.sh ]]; then source /etc/dev-shell-env.sh; else source ${devShellEnv}; fi" \
        --set BASH_ENV "/etc/dev-shell-env.sh"
    '';
  };
in
{
  programs.zoxide = {
    enable = true;
    enableBashIntegration = true;
    enableZshIntegration = true;
  };

  environment.etc."dev-shell-env.sh".source = devShellEnv;
  environment.etc."dev-shell-env.json".source = devShellEnvJson;

  programs.bash.interactiveShellInit = ''
    if [[ -n "''${VSCODE_INJECTION:-}" || "''${TERM_PROGRAM:-}" == "vscode" ]] && [[ -r /etc/dev-shell-env.sh ]]; then
      source /etc/dev-shell-env.sh
    fi
  '';

  environment.systemPackages = [ zoxideNu devShellNu zellijApp herdrApp vscodeDev ];
}
