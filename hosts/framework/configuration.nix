# Framework Desktop — full AMD (Ryzen AI Max / "Strix Halo", Radeon 8060S iGPU).
# No NVIDIA, no CUDA: the dGPU sections of the other hosts are intentionally absent.
#
# Strix Halo (gfx1151) needs kernel >= 6.15 and Mesa >= 25.1. Like the laptop,
# rebuild.sh refreshes nixos-unstable on every build; an old channel cannot
# drive the GPU or the MT7925 Wi-Fi.

{ config, pkgs, lib, ... }:

{
  imports =
    [ # Include the results of the hardware scan.
      ./hardware-configuration.nix
      ../common/dev-terminal.nix
      ../common/cli.nix
      ../common/flatpak.nix
      ../common/sway.nix
      # NOTE: ./vm.nix (GNOME Boxes/QEMU clipboard, shared folders, USB) is
      # intentionally *not* imported now that this runs on bare metal. Add the
      # line back if you boot this config in a VM:
      #   ./vm.nix
      ./services/ollama.nix
    ];

  # --------------------------------------------------------------- boot -----
  boot.loader.systemd-boot.enable = true;
  boot.loader.efi.canTouchEfiVariables = true;
  boot.loader.systemd-boot.configurationLimit = 10;

  # Latest packaged kernel for the Ryzen AI Max GPU, MT7925 Wi-Fi and
  # the 5GbE NIC (takes effect after reboot).
  boot.kernelPackages = pkgs.linuxPackages_latest;

  # amd-pstate in active mode = best frequency scaling on Zen 5;
  # iommu=pt avoids host DMA translation overhead on unified GPU memory while keeping VFIO/libvirtd working.
  boot.kernelParams = [ "amd_pstate=active" "iommu=pt" ];

  networking.hostName = "framework";

  # ------------------------------------------------------------ network -----
  networking.networkmanager.enable = true;

  # ------------------------------------------------------------- storage ----
  # Fixed data NVMe: mount independently of desktop login-time automount.
  fileSystems."/mnt/fakedrive" = {
    device = "/dev/disk/by-uuid/87596b17-e730-4390-8625-70704a893461";
    fsType = "ext4";
    options = [ "nofail" "noatime" "x-systemd.device-timeout=10s" ];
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
  # Wi-Fi / Bluetooth / GPU firmware blobs (MT7925, amdgpu).
  hardware.enableRedistributableFirmware = true;

  hardware.bluetooth.enable = true;
  hardware.bluetooth.powerOnBoot = true;

  hardware.graphics = {
    enable = true;
    enable32Bit = true; # 32-bit Vulkan/OpenGL for Steam & Wine
    # ROCm for the 8060S (gfx1151) is available but very large; uncomment if
    # you actually want it (render/video groups are already included below):
    # extraPackages = with pkgs; [ rocmPackages.clr.icd ];
  };

  # Framework firmware updates (BIOS/EC) through LVFS.
  services.fwupd.enable = true;

  # Desktop-friendly power/thermal handling for AMD.
  services.power-profiles-daemon.enable = true;
  services.thermald.enable = false;

  # Plenty of RAM on this box, but a small zram device keeps things snappy.
  zramSwap = {
    enable = true;
    memoryPercent = 15;
  };

  # ------------------------------------------------------------ desktop -----
  # Shared Wayland desktop stack (greetd/tuigreet + Sway + fonts + portals)
  # lives in ../common/sway.nix.

  # Previous COSMIC setup, retained for easy rollback:
  # services.xserver.enable = true;
  # services.desktopManager.cosmic.enable = true;
  # services.displayManager.cosmic-greeter.enable = true;

  # Previous GNOME setup, retained for easy rollback:
  # services.displayManager.gdm.enable = true;
  # services.desktopManager.gnome.enable = true;

  services.xserver.xkb = {
    layout = "us";
    variant = "";
  };

  services.printing.enable = true;

  # -------------------------------------------------------------- audio -----
  services.pulseaudio.enable = false;
  security.rtkit.enable = true;
  services.pipewire = {
    enable = true;
    alsa.enable = true;
    alsa.support32Bit = true;
    pulse.enable = true;
  };

  # -------------------------------------------------------------- users -----
  users.users.nick = {
    isNormalUser = true;
    description = "nick";
    extraGroups = [
      "networkmanager"
      "wheel"
      "video"
      "render"
      "input"
      "docker"
      "libvirtd"
    ];
    packages = with pkgs; [
      # Previous GNOME apps/extensions, retained but disabled for now:
      # gnome-boxes
      # gnome-extension-manager
      # gnome-tweaks
      # gnomeExtensions.dash-to-dock
      # gnomeExtensions.caffeine
      # gnomeExtensions.blur-my-shell
      # gnomeExtensions.logo-menu
      # gnomeExtensions.paperwm

      # general
      firefox-bin
      time
      neovim
      # nvim-treesitter needs the CLI to compile parsers; nvim itself is above.
      tree-sitter
      yazi
      git
      gh
      btop
      kitty
      eza
      fzf
      starship
      lazygit
      libvirt
      libreoffice
      ripgrep
      nodejs_latest
      fd
      unzip
      transmission_4-gtk
      xournalpp
      vlc
      typst
      zathura
      nushell
      docker
      helix
      bat
      texliveFull
      python3
      uv
      yt-dlg
      distrobox

      # rust
      # rust-analyzer

      # AMD GPU / monitoring
      amdgpu_top
      radeontop
      vulkan-tools
      mesa-demos
      nvtopPackages.amd
      lm_sensors
      pciutils
      usbutils

      # gaming
      mangohud
      goverlay
    ];
  };

  # Previous GNOME autologin workaround, retained but disabled for COSMIC/Greetd:
  # https://github.com/NixOS/nixpkgs/issues/103746#issuecomment-945091229
  # systemd.services."getty@tty1".enable = false;
  # systemd.services."autovt@tty1".enable = false;

  # Allow unfree packages
  nixpkgs.config.allowUnfree = true;

  # Keep man/info pages, but skip large or uncached documentation outputs.
  # These previously broke the system build with python3.12-doc.
  environment.extraOutputsToInstall = lib.mkForce [ "man" "info" ];

  # ------------------------------------------------------- system packages --
  environment.systemPackages = with pkgs; [
    vim
    zsh-fzf-history-search
    # VS Code with Rust/Odin/uv on PATH is installed by common/dev-terminal.nix.
    protonup-ng
    lutris
    xdg-utils
    # Wayland clipboard helpers for CLI tools, editors, and Sway screenshot bindings.
    wl-clipboard # wl-copy / wl-paste in Wayland
    xclip        # legacy clients running through XWayland
    cmake
    gnumake
    libvterm
    libtool
    openssl.dev
    rustup
    zlib
    pkg-config
  ];

  # --------------------------------------------------------------- git -----
  # Default commit identity; user/repository Git config can override this.
  programs.git = {
    enable = true;
    config.user = {
      name = "Nick Lamprinidis";
      email = "nlamprinidis@eagle.org";
    };
  };

  # ------------------------------------------------------------ services ----
  services.openssh.enable = true;

  # Expose Ollama to the local LAN only (192.168.1.0/24); firewall blocks all other subnets.
  services.strixHaloOllama = {
    host = "0.0.0.0";
    openFirewall = false;
    allowedSubnets = [ "192.168.1.0/24" ];
  };

  # --------------------------------------------------------- state version --
  # This value determines the NixOS release from which the default settings for
  # stateful data were taken. Leave it at the release of the first install.
  # 26.05 is this host's install release, not a package-version pin.
  system.stateVersion = "26.05";

  # --------------------------------------------------------------- shell ----
  programs.zsh = {
    enable = true;
    enableCompletion = true;
    autosuggestions.enable = true;
    syntaxHighlighting.enable = true;

    ohMyZsh = {
      enable = true;
      plugins = [ "git" ];
      theme = "robbyrussell";
    };
  };

  users.defaultUserShell = pkgs.nushell;
  users.users.nick.shell = pkgs.nushell;
  # nix-command = the `nix build` / `nix shell` / `nix profile` / `nix store`
  # subcommands; it does not involve lockfiles or inputs.
  nix.settings.experimental-features = [ "nix-command" ];

  # -------------------------------------------------------- virtualisation --
  virtualisation.libvirtd.enable = true;
  programs.virt-manager.enable = true;
  virtualisation.docker.enable = true;

  # ld fix
  programs.nix-ld.enable = true;
  programs.nix-ld.libraries = with pkgs; [
    gcc
    glibc
    zlib
    cmake
    gnumake
    openssl
    # Prebuilt GUI binaries: X11/Wayland + GPU + fonts
    # (libxcb / libxkbcommon / libvulkan / libEGL / libwayland-client).
    libxcb
    libxkbcommon
    libX11
    libXcursor
    libXrandr
    libXi
    libXinerama
    wayland
    vulkan-loader
    libGL
    libglvnd
    fontconfig
    freetype
    harfbuzz
    # More of what electron-ish prebuilt GUIs dlopen: X11 key and
    # window-management helpers, audio, notifications, DRM/GBM.
    libxcb-keysyms
    libxcb-wm
    alsa-lib
    libpulseaudio
    libnotify
    libdrm
    libgbm
  ];

  # Zellij (terminal/multiplexer) + nvim as the editor, plus Wayland defaults.
  environment.sessionVariables = {
    EDITOR = "nvim";
    VISUAL = "nvim";
    GIT_EDITOR = "nvim";
    STEAM_EXTRA_COMPAT_TOOLS_PATHS = "\${HOME}/.steam/root/compatibilitytools.d";
    NIXOS_OZONE_WL = "1";
    MOZ_ENABLE_WAYLAND = "1";
    ELECTRON_OZONE_PLATFORM_HINT = "auto";
  };

  # ------------------------------------------------------------- gaming -----
  programs.steam = {
    enable = true;
    remotePlay.openFirewall = true;
    dedicatedServer.openFirewall = true;
    protontricks.enable = true;
  };
  programs.steam.gamescopeSession.enable = true;
  programs.gamemode.enable = true;

  # ------------------------------------------------------------- nix gc -----
  nix.gc = {
    automatic = true;
    dates = "weekly";
    options = "--delete-older-than 15d";
  };
  nix.settings.auto-optimise-store = true;
}
