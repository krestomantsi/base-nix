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

  devShellEnv = pkgs.runCommand "dev-shell-env.sh" {
    inherit (devShellDrv) nativeBuildInputs buildInputs;
  } ''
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
    # The Copilot agent runtime dlopens OpenSSL for its TLS/proxy handling.
    devLibPath="${lib.makeLibraryPath [ pkgs.stdenv.cc.cc.lib pkgs.zlib pkgs.openssl pkgs.libGL pkgs.libx11 ]}"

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
    } > "$out"
  '';

  # Launch the precomputed dev-shell environment, keeping the caller's cwd.
  devShell = pkgs.writeShellScript "zellij-dev-shell" ''
    if [[ -r /etc/dev-shell-env.sh ]]; then
      source /etc/dev-shell-env.sh
    else
      source ${devShellEnv}
    fi

    # Keep POSIX -c/-ic/-lic compatibility when a caller invokes $SHELL -c ...
    for arg in "$@"; do
      if [[ "$arg" == -*c* ]]; then
        exec ${pkgs.bashInteractive}/bin/bash "$@"
      fi
    done
    exec ${lib.getExe pkgs.nushell} --login
  '';

  zellijLauncher = pkgs.writeShellScript "zellij-dev-launcher" ''
    export SHELL=${devShell}

    if [[ $# -eq 0 ]]; then
      exec ${pkgs.zellij}/bin/zellij options --default-shell ${devShell}
    fi

    if [[ "$1" == "terminal" ]]; then
      shift
      for arg in "$@"; do
        if [[ "$arg" == "-h" || "$arg" == "--help" || "$arg" == "-V" || "$arg" == "--version" || "$arg" == "options" || "$arg" == "help" || "$arg" == "-e" || "$arg" == "--" ]]; then
          exec ${pkgs.zellij}/bin/zellij terminal "$@"
        fi
      done
      exec ${pkgs.zellij}/bin/zellij terminal "$@" options --default-shell ${devShell}
    fi

    for arg in "$@"; do
      if [[ "$arg" == "-h" || "$arg" == "--help" || "$arg" == "-V" || "$arg" == "--version" || "$arg" == "options" || "$arg" == "help" ]]; then
        exec ${pkgs.zellij}/bin/zellij "$@"
      fi
    done

    case "$1" in
      setup|web|action|ac|list-sessions|ls|list-aliases|la|kill-session|k|delete-session|d|kill-all-sessions|ka|delete-all-sessions|da|run|r|plugin|p|edit|e|pipe|subscribe|prompt|watch|w)
        exec ${pkgs.zellij}/bin/zellij "$@"
        ;;
      *)
        exec ${pkgs.zellij}/bin/zellij "$@" options --default-shell ${devShell}
        ;;
    esac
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

  programs.bash.interactiveShellInit = ''
    if [[ -n "''${VSCODE_INJECTION:-}" || "''${TERM_PROGRAM:-}" == "vscode" ]] && [[ -r /etc/dev-shell-env.sh ]]; then
      source /etc/dev-shell-env.sh
    fi
  '';

  environment.systemPackages = [ zoxideNu zellijApp vscodeDev ];
}
