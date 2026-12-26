# Raspberry Pi 5 (`raspberry`) — minimal ARM64 app host for ~/yggdrasil and
# ~/rust_repo, with the lightest practical Wayland desktop (Sway + greetd).
#
# Plain NixOS (`nixos-unstable`, no flakes). Use hosts/raspberry/rebuild.sh to
# refresh root's channel and switch/install.
#
# Notes:
#   * Official NixOS Pi 5 boot path (nixos-unstable): Raspberry Pi EEPROM &
#     firmware -> U-Boot -> generic-extlinux-compatible (/boot/extlinux).
#     (worproject/rpi5-uefi was archived in Feb 2025 and has issues on newer
#     BCM2712 D0 boards / EEPROMs, so U-Boot + extlinux is used directly.)
#   * Mainline Linux (linuxPackages_latest, 7.3+) handles BCM2712, RP1
#     PCIe/USB/Ethernet, V3D/VC4, and Wi-Fi directly.
#   * All desktop/media/browser/gaming GUI packages are omitted; only Sway +
#     foot + wmenu + wofi + swaybg + grim/slurp + i3status are installed for a
#     minimal local session.

{ config, pkgs, lib, ... }:

let
  # Compiled raygui shared library linked by yggdrasil's Odin binary.
  rayguiLib = pkgs.callPackage ../../shells/common/raygui.nix { };

  # NixOS's zoxide module has no Nushell integration; vendor autoload keeps
  # user config untouched without importing the desktop dev-terminal module.
  zoxideNu = pkgs.runCommand "zoxide-nushell-autoload" { } ''
    mkdir -p "$out/share/nushell/vendor/autoload"
    ${lib.getExe pkgs.zoxide} init nushell > "$out/share/nushell/vendor/autoload/zoxide.nu"
  '';

  # Precompute the full compiler, linker, pkg-config and tool environment from
  # shells/dev/shell.nix at NixOS build time so Zellij terminals/panes launch
  # with it directly without importing the desktop dev-terminal module (which
  # also pulls in VS Code and herdr).
  devShellDrv = import ../../shells/dev/shell.nix { inherit pkgs; };

  devShellEnvDir = pkgs.runCommand "dev-shell-env" {
    inherit (devShellDrv) nativeBuildInputs buildInputs;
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
if ("ZELLIJ" in $env) and ("/etc/dev-shell-env.json" | path exists) {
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
in
{
  imports = [
    ./hardware-configuration.nix
    ../common/cli.nix
    ./services/caddy.nix
    ./services/duckdns.nix
    ./services/manoula.nix
    ./services/yggdrasil.nix
  ];

  # --------------------------------------------------------------- boot -----
  # Official NixOS Pi 5 boot path: Pi firmware -> U-Boot -> extlinux.conf.
  boot.loader.grub.enable = false;
  boot.loader.systemd-boot.enable = false;
  boot.loader.generic-extlinux-compatible = {
    enable = true;
    configurationLimit = 10;
  };

  # Mainline latest kernel for Pi 5 (BCM2712, RP1 PCIe/Ethernet/USB, V3D/VC4, Wi-Fi).
  # Matches Hydra's nixos.sd_image_new_kernel.aarch64-linux image.
  boot.kernelPackages = pkgs.linuxPackages_latest;

  # Ensure kernel boot messages remain visible on HDMI after U-Boot hands off.
  boot.kernelParams = [ "console=tty0" ];

  # Keep Pi 5 PCIe + RP1 southbridge (USB/Ethernet) + NVMe + VC4 modules in
  # stage 1 even after nixos-generate-config overwrites hardware-configuration.nix.
  boot.initrd.availableKernelModules = [
    "pcie-brcmstb"
    "clk-rp1"
    "rp1_pci"
    "pinctrl-rp1"
    "nvme"
    "usb_storage"
    "uas"
    "usbhid"
    "sd_mod"
    "vc4"
  ];

  # Only copy Pi 5 (BCM2712) device trees into /boot instead of all ARM64 DTBs.
  hardware.deviceTree.filter = "bcm2712*-rpi-*.dtb";

  networking.hostName = "raspberry";

  # ------------------------------------------------------------ network -----
  networking.networkmanager.enable = true;
  # Avoid Wi-Fi dropouts / high latency on Raspberry Pi onboard Wi-Fi.
  networking.networkmanager.wifi.powersave = false;

  networking.firewall = {
    enable = true;
    allowedTCPPorts = [
      22   # SSH
      5151 # rust_repo (Loco server)
      5152 # yggdrasil HTTP server
      8080 # Caddy HTTPS -> 127.0.0.1:8181 (manoula)
    ];
    trustedInterfaces = [ "tailscale0" ];
  };

  # --------------------------------------------------------------- time -----
  time.timeZone = "Europe/Athens";

  i18n.defaultLocale = "en_US.UTF-8";

  i18n.extraLocaleSettings = {
    LC_ADDRESS = "el_GR.UTF-8";
    LC_IDENTIFICATION = "el_GR.UTF-8";
    LC_MEASUREMENT = "el_GR.UTF-8";
    LC_MONETARY = "el_GR.UTF-8";
    LC_NAME = "el_GR.UTF-8";
    LC_NUMERIC = "el_GR.UTF-8";
    LC_PAPER = "el_GR.UTF-8";
    LC_TELEPHONE = "el_GR.UTF-8";
    LC_TIME = "el_GR.UTF-8";
  };

  # ------------------------------------------------------------ hardware ----
  # Broadcom/Cypress Wi-Fi/BT firmware (CYW43455) and other redistributable blobs.
  hardware.enableRedistributableFirmware = true;
  hardware.firmware = [ pkgs.raspberrypiWirelessFirmware ];

  # Mesa V3D / VC4 KMS+DRM acceleration for Sway Wayland on Pi 5.
  hardware.graphics.enable = true;

  # Compressed RAM swap helps when hosting yggdrasil (~1.7 GB+ routing graph)
  # alongside rust_repo builds/containers on a Pi 5.
  zramSwap = {
    enable = true;
    memoryPercent = 50;
  };

  # Tune VM reclaim for zram without disk swap, and minimize microSD wear.
  boot.kernel.sysctl = {
    "vm.swappiness" = 100;
    "vm.page-cluster" = 0;
    "vm.watermark_boost_factor" = 0;
    "vm.watermark_scale_factor" = 125;
  };

  boot.tmp.cleanOnBoot = true;
  fileSystems."/".options = [ "noatime" ];

  # --------------------------------------------------- lightweight desktop --
  # Minimal TUI greeter (~2 MB RAM) launching Sway directly on TTY1 — no Xorg,
  # no GDM/LightDM, no PipeWire/PulseAudio, no Bluetooth, no desktop bloat.
  services.greetd = {
    enable = true;
    useTextGreeter = true;
    settings.default_session = {
      command = "${lib.getExe pkgs.tuigreet} --time --remember --cmd sway";
      user = "greeter";
    };
  };

  programs.sway = {
    enable = true;
    wrapperFeatures.gtk = false;
    xwayland.enable = false;
    # Override defaults to drop pulseaudio/brightnessctl while keeping
    # lightweight Wayland utilities matching ~/base/config/sway/config.
    extraPackages = with pkgs; [
      foot     # ultra-light Wayland terminal (Mod+Return / Mod+space)
      wmenu    # ultra-light Wayland dmenu launcher (Mod+Shift+d)
      wofi     # Wayland drun launcher replacing rofi (Mod+d)
      swaybg   # wallpaper setter (replaces feh)
      swaylock
      swayidle
      grim     # screenshots (replaces scrot)
      slurp    # region selection for grim (replaces flameshot)
      i3status
    ];
  };

  # Sway enables graphical-desktop defaults (PipeWire, speech-dispatcher, GTK
  # portals); turn them off so the Pi stays a minimal terminal/server desktop.
  services.pipewire.enable = false;
  services.pulseaudio.enable = false;
  services.speechd.enable = false;
  xdg.portal.enable = lib.mkForce false;

  # Pi 5 mainline vc4 + 4K TVs can black-screen at 3840x2160@30Hz; default to 1080p@60Hz.
  environment.etc."sway/config.d/10-output.conf".text = ''
    output * mode 1920x1080@60Hz
  '';

  fonts.packages = with pkgs; [ nerd-fonts.fira-code ];
  console.keyMap = "us";

  # -------------------------------------------------------------- users -----
  users.defaultUserShell = pkgs.nushell;

  users.users.nick = {
    isNormalUser = true;
    description = "nick";
    shell = pkgs.nushell;
    extraGroups = [
      "networkmanager"
      "wheel"
      "video"
      "render"
      "input"
      "docker"
    ];
    packages = with pkgs; [
      # minimal CLI utilities (no GUI apps)
      neovim
      tree-sitter
      git
      gh
      htop
      ripgrep
      fd
      fzf
      bat
      eza
      starship
      unzip
      pciutils
      usbutils
      lazygit
      yazi
    ];
  };

  # Allow unfree packages if needed by firmware or tooling.
  nixpkgs.config.allowUnfree = true;

  # Keep man/info pages, skip large/uncached doc outputs.
  environment.extraOutputsToInstall = lib.mkForce [ "man" "info" ];

  # ------------------------------------------------------- system packages --
  # Rust, Odin, and the native toolchains/libraries needed to build and host
  # ~/yggdrasil and ~/rust_repo (Docker + native builds + backups + uv scripts).
  environment.systemPackages = with pkgs; [
    zoxideNu
    devShellNu
    zellijApp
    wl-clipboard

    # Odin + yggdrasil/manoula hosting/build tools
    odin
    ols
    emscripten
    just
    sqlite
    curl
    gcc
    binutils

    # Rust + rust_repo hosting/build tools
    rustup
    pkg-config
    cmake
    gnumake
    openssl.dev
    zlib
    netcdf
    hdf5
    trunk
    wasm-bindgen-cli
    binaryen

    # Python (uv scripts in rust_repo/docker_setup.sh & yggdrasil helpers)
    uv
    python3

    # Archive helpers used by yggdrasil/backup_server.sh & rust_repo/docker_setup.sh
    gnutar
    gzip
  ];

  # --------------------------------------------------------------- git -----
  programs.git = {
    enable = true;
    config.user = {
      name = "Nick Lamprinidis";
      email = "nlamprinidis@eagle.org";
    };
  };

  # --------------------------------------------------------------- shell ----
  programs.zoxide = {
    enable = true;
    enableBashIntegration = true;
  };

  environment.etc."dev-shell-env.sh".source = devShellEnv;
  environment.etc."dev-shell-env.json".source = devShellEnvJson;

  environment.variables = {
    EDITOR = "nvim";
    VISUAL = "nvim";
    GIT_EDITOR = "nvim";
  };

  # ------------------------------------------------------------ services ----
  services.journald.settings.Journal = {
    SystemMaxUse = "100M";
    RuntimeMaxUse = "50M";
  };

  services.openssh = {
    enable = true;
    settings.PermitRootLogin = "no";
  };

  services.tailscale.enable = true;

  # Native ARM64 Android container for testing ~/manoula's APK locally.
  # Kernel already has CONFIG_ANDROID_BINDER_IPC, BINDERFS, and PSI enabled.
  virtualisation.waydroid = {
    enable = true;
    package = pkgs.waydroid-nftables;
  };

  # Docker for ~/rust_repo/docker_setup.sh (runs rust-server-instance on :5151).
  virtualisation.docker = {
    enable = true;
    autoPrune = {
      enable = true;
      dates = "weekly";
    };
    daemon.settings = {
      "log-driver" = "json-file";
      "log-opts" = {
        "max-size" = "10m";
        "max-file" = "3";
      };
    };
  };

  # Runtime libraries for uv's managed CPython and dynamically linked yggdrasil
  # binaries (yggdrasil compiles GUI+server into one Odin binary that links
  # libcurl, raylib, raygui, and GL/X11/Wayland even when running `serve`).
  programs.nix-ld.enable = true;
  programs.nix-ld.libraries = with pkgs; [
    stdenv.cc.cc.lib
    glibc
    zlib
    openssl
    sqlite
    curl
    netcdf
    hdf5
    raylib
    rayguiLib
    libGL
    libx11
    libxrandr
    libxi
    libxcursor
    libxinerama
    wayland
    libxkbcommon
  ];

  # --------------------------------------------------------- state version --
  # Install release of this host. Leave at the release of the first install.
  system.stateVersion = "27.05";

  # ------------------------------------------------------------- nix gc -----
  nix.settings.experimental-features = [ "nix-command" ];
  nix.optimise = {
    automatic = true;
    dates = [ "weekly" ];
  };
  nix.gc = {
    automatic = true;
    dates = "weekly";
    options = "--delete-older-than 15d";
  };
}
