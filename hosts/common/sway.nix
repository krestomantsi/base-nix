# Shared Wayland desktop stack (greetd/tuigreet + Sway) for laptop and framework.
# Keybindings live in the user dotfiles (~/base/config/sway -> ~/.config/sway),
# not in a NixOS-generated /etc/sway/config.
{ pkgs, lib, ... }:

{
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
      swappy
      # Auth prompts & icon/emoji theme
      polkit_gnome
      adwaita-icon-theme
    ];
  };

  services.blueman.enable = true;
  security.polkit.enable = true;

  # Unlock ~/.local/share/keyrings/login.keyring on greetd login so `gh`,
  # git credentials, VS Code, etc. keep working under Sway.
  services.gnome.gnome-keyring.enable = true;
  security.pam.services.greetd.enableGnomeKeyring = true;

  xdg.portal = {
    enable = true;
    wlr.enable = true;
    extraPortals = with pkgs; [ xdg-desktop-portal-gtk ];
  };

  fonts.packages = with pkgs; [
    nerd-fonts.fira-code
    roboto-mono
    cascadia-code
    font-awesome
    noto-fonts-color-emoji
  ];
}
