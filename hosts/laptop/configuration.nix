# Laptop — AMD CPU + NVIDIA dGPU (CUDA), hybrid graphics.
#
# Same structure as hosts/framework (default.nix + rebuild.sh, 26.05
# option names, shared nix-ld GUI libraries, dev tooling), with the
# laptop-specific parts kept: NVIDIA/CUDA, PRIME power management, touchpad,
# wacom, battery/power tuning.
#
# Deliberate differences from hosts/framework:
#   * system.stateVersion stays 23.11 — it must match this machine's *install*
#     release, not the framework's fresh 26.05 install. Do not bump it.
#   * kernel follows linuxPackages_latest. The NVIDIA driver comes from that
#     same kernel package set, so its module is built for the selected kernel.
#   * CUDA: nixpkgs.config.cudaSupport + the cuda-maintainers cache.

{ config, pkgs, lib, ... }:

{
  imports =
    [ # Include the results of the hardware scan.
      ./hardware-configuration.nix
      ../common/dev-terminal.nix
      ../common/cli.nix
      ../common/flatpak.nix
    ];

  # --------------------------------------------------------------- boot -----
  boot.loader.systemd-boot.enable = true;
  boot.loader.efi.canTouchEfiVariables = true;
  boot.loader.systemd-boot.configurationLimit = 10;

  # Latest packaged kernel (takes effect after reboot).
  boot.kernelPackages = pkgs.linuxPackages_latest;

  # amd-pstate in active mode = best frequency scaling on the AMD CPU.
  # powersupersave enables aggressive PCIe ASPM; NVMe latency cap allows
  # low-power PS states without breaking s2idle resume.
  boot.kernelParams = [
    "amd_pstate=active"
    "pcie_aspm.policy=powersupersave"
    "nvme_core.default_ps_max_latency_us=5500"
  ];

  # Allow NVIDIA dGPU to enter S0ix (s2idle) low-power state during suspend.
  boot.extraModprobeConfig = ''
    options nvidia NVreg_EnableS0ixPowerManagement=1
  '';

  networking.hostName = "laptop";

  # ------------------------------------------------------------ network -----
  networking.networkmanager.enable = true;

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
  # Wi-Fi / Bluetooth / GPU firmware blobs.
  hardware.enableRedistributableFirmware = true;

  hardware.bluetooth.enable = true;
  hardware.bluetooth.powerOnBoot = true;

  hardware.graphics = {
    enable = true;
    enable32Bit = true; # 32-bit Vulkan/OpenGL for Steam & Wine
  };

  # ------------------------------------------------------------- nvidia -----
  # AMD iGPU drives the desktop; NVIDIA RTX 3050 Ti Mobile runs via PRIME
  # offload with fine-grained RTD3 power management (~0 W suspended at idle).
  services.xserver.videoDrivers = [ "amdgpu" "nvidia" ];

  hardware.nvidia.modesetting.enable = true;
  hardware.nvidia.powerManagement.enable = true;
  hardware.nvidia.powerManagement.finegrained = true;
  hardware.nvidia.open = false;
  hardware.nvidia.nvidiaSettings = true;
  hardware.nvidia.package = config.boot.kernelPackages.nvidiaPackages.stable;
  hardware.nvidia.prime = {
    offload = {
      enable = true;
      enableOffloadCmd = true; # provides `nvidia-offload`
    };
    amdgpuBusId = "PCI:5:0:0";
    nvidiaBusId = "PCI:1:0:0";
  };

  # Stable, colon-free symlink for the AMD iGPU KMS node. wlroots splits
  # WLR_DRM_DEVICES on ':', so /dev/dri/by-path/pci-0000:05:00.0-card breaks.
  services.udev.extraRules = ''
    SUBSYSTEM=="drm", KERNEL=="card[0-9]*", KERNELS=="0000:05:00.0", DRIVERS=="amdgpu", SYMLINK+="dri/amd-igpu"
  '';

  nixpkgs.config.cudaSupport = true;

  nix.settings = {
    substituters = [ "https://cuda-maintainers.cachix.org" ];
    trusted-public-keys = [
      "cuda-maintainers.cachix.org-1:0dq3bujKpuEPMCX6U4WylrUDZ9JyUG0VpVZa7CNfq5E="
    ];
  };

  # ------------------------------------------------------- power / thermal ---
  powerManagement.enable = true;
  powerManagement.powertop.enable = false; # replaced by TLP to avoid conflicts
  services.power-profiles-daemon.enable = false; # conflicts with TLP
  services.thermald.enable = false; # Intel-only

  services.tlp = {
    enable = true;
    settings = {
      CPU_SCALING_GOVERNOR_ON_AC = "performance";
      CPU_SCALING_GOVERNOR_ON_BAT = "powersave";

      CPU_ENERGY_PERF_POLICY_ON_AC = "balance_performance";
      CPU_ENERGY_PERF_POLICY_ON_BAT = "power";

      CPU_BOOST_ON_AC = 1;
      CPU_BOOST_ON_BAT = 0;

      PLATFORM_PROFILE_ON_AC = "balanced";
      PLATFORM_PROFILE_ON_BAT = "quiet";

      # Adaptive Backlight Management on AMD Cezanne eDP panel (battery only).
      AMDGPU_ABM_LEVEL_ON_AC = 0;
      AMDGPU_ABM_LEVEL_ON_BAT = 3;

      PCIE_ASPM_ON_AC = "default";
      PCIE_ASPM_ON_BAT = "powersupersave";

      WIFI_PWR_ON_AC = "off";
      WIFI_PWR_ON_BAT = "on";

      SOUND_POWER_SAVE_ON_AC = 0;
      SOUND_POWER_SAVE_ON_BAT = 0; # avoid HDA/PipeWire wake pops & dropouts

      RUNTIME_PM_ON_AC = "auto";
      RUNTIME_PM_ON_BAT = "auto";

      USB_AUTOSUSPEND = 1;

      # Cap battery charge at 80% for longevity (Zenbook exposes end threshold only).
      STOP_CHARGE_THRESH_BAT0 = 80;
    };
  };

  zramSwap = {
    enable = true;
    memoryPercent = 25;
  };

  # Laptop firmware (EC/BIOS) through LVFS.
  services.fwupd.enable = true;

  # ------------------------------------------------------------ desktop -----
  # Lightweight Wayland desktop: greetd/tuigreet + Sway on the AMD iGPU.
  # Keeps xwayland enabled for Steam/legacy apps; Xorg itself is not started.
  services.xserver.enable = false;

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
    wrapperFeatures.gtk = true;
    xwayland.enable = true;
    extraPackages = with pkgs; [
      # Terminal, launchers & bar
      foot
      wofi
      wmenu
      waybar
      i3status
      # Wallpaper, lock, idle & power menu
      swaybg
      swaylock
      swayidle
      wlogout
      # Audio, media & brightness
      pavucontrol
      playerctl
      brightnessctl
      # Bluetooth & network trays/GUIs
      blueman
      networkmanagerapplet
      # Display / monitor management
      wdisplays
      wlr-randr
      kanshi
      # Notifications, clipboard & screenshots
      mako
      libnotify
      cliphist
      grim
      slurp
      # Auth prompts & icon/emoji theme
      polkit_gnome
      adwaita-icon-theme
    ];
  };

  services.blueman.enable = true;
  security.polkit.enable = true;

  xdg.portal = {
    enable = true;
    wlr.enable = true;
    extraPortals = with pkgs; [ xdg-desktop-portal-gtk ];
  };

  # Previous COSMIC setup, retained for easy rollback:
  # services.xserver.enable = true;
  # services.desktopManager.cosmic.enable = true;
  # services.displayManager.cosmic-greeter.enable = true;

  # Previous GNOME setup, retained for easy rollback:
  # services.displayManager.gdm.enable = true;
  # services.desktopManager.gnome.enable = true;

  fonts.packages = with pkgs; [
    nerd-fonts.fira-code
    roboto-mono
    cascadia-code
    font-awesome
    noto-fonts-color-emoji
  ];

  services.xserver.xkb = {
    layout = "us";
    variant = "";
  };

  # Touchpad.
  services.libinput.enable = true;

  # Stylus.
  services.xserver.wacom.enable = true;

  services.printing.enable = false;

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
      alacritty
      unzip
      transmission_4-gtk
      xournalpp
      vlc
      typst
      zathura
      nushell
      docker
      helix
      unixtools.watch
      bat
      texliveFull
      python3
      uv
      distrobox

      # rust
      rust-analyzer
      bacon
      cargo-wizard

      # GPU / monitoring (AMD + NVIDIA + battery)
      amdgpu_top
      nvtopPackages.nvidia
      libva-utils
      vulkan-tools
      mesa-demos
      lm_sensors
      pciutils
      usbutils
      powertop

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
    # COSMIC manages the desktop clipboard; these expose it to CLI tools and editors.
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
    git-graph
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

  # --------------------------------------------------------- state version --
  # Install release of this machine. Do NOT bump to 26.05 (that is the
  # framework's fresh install); stateVersion must stay at the release the
  # stateful data was created with.
  system.stateVersion = "23.11";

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
    # Prebuilt GUI binaries: X11/Wayland + GPU + fonts.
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
    # X11 key/window-management helpers, audio, notifications, DRM/GBM.
    libxcb-keysyms
    libxcb-wm
    alsa-lib
    libpulseaudio
    libnotify
    libdrm
    libgbm
  ];

  # Zellij (terminal/multiplexer) + nvim as the editor, Wayland + AMD iGPU
  # defaults (keep video decode & Sway off the NVIDIA dGPU).
  environment.sessionVariables = {
    EDITOR = "nvim";
    VISUAL = "nvim";
    GIT_EDITOR = "nvim";
    STEAM_EXTRA_COMPAT_TOOLS_PATHS = "\${HOME}/.steam/root/compatibilitytools.d";
    NIXOS_OZONE_WL = "1";
    MOZ_ENABLE_WAYLAND = "1";
    ELECTRON_OZONE_PLATFORM_HINT = "auto";
    LIBVA_DRIVER_NAME = "radeonsi";
    VDPAU_DRIVER = "radeonsi";
    WLR_DRM_DEVICES = "/dev/dri/amd-igpu";
    # Default remote Ollama endpoint on the Framework Strix Halo desktop (LAN).
    OLLAMA_BASE_URL = "http://192.168.1.100:11434";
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
