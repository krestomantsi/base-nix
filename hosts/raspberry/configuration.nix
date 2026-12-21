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
#     foot + wmenu + i3status are installed for a minimal local session.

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
in
{
  imports = [
    ./hardware-configuration.nix
    ../common/cli.nix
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
    # Override defaults to drop pulseaudio/brightnessctl/grim.
    extraPackages = with pkgs; [
      foot     # ultra-light Wayland terminal (Mod+Enter)
      wmenu    # ultra-light Wayland launcher (Mod+d)
      swaylock
      swayidle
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
      tmux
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
    wl-clipboard

    # Odin + yggdrasil hosting/build tools
    odin
    ols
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
