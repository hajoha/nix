{
  lib,
  config,
  pkgs,
  inputs,
  nixgl,
  ...
}:
{
  imports = [
    ../../modules/home/profiles/base.nix
    ../../modules/home/profiles/desktop.nix
  ];

  gtk = {
    enable = true;
    font = {
      name = "DejaVu Sans";
      size = 10;
    };
  };

  home.stateVersion = "23.11";
  programs.home-manager = {
    enable = true;
  };

  gtk.gtk4.theme = config.gtk.theme;
  programs.firefox.configPath = ".mozilla/firefox";
  home.packages = with pkgs; [
    signal-desktop
    networkmanagerapplet
    ansible # ansible-playbook, ansible-galaxy, ...
    remmina # RDP/VNC/SPICE client
    openssl
    file-roller # archive GUI ("Archive Manager"): zip, 7z, tar…; Nautilus: Open With
    wdisplays # arrange monitors by drag & drop (live only; persist in kanshi below)
  ];

  # Monitor profiles, applied automatically when the set of connected screens
  # matches. niri's output blocks (modules/home/desktop/niri/config.kdl) stay
  # the defaults; kanshi overrides them per setup. New setup: arrange it in
  # wdisplays, read the result with `niri msg outputs`, add a profile here
  # (criteria = connector name, or "Make Model Serial" to tell monitors apart).
  services.kanshi = {
    enable = true;
    settings = [
      {
        profile.name = "undocked";
        profile.outputs = [
          {
            criteria = "eDP-1";
            status = "enable";
            mode = "1920x1200";
            position = "0,0";
            scale = 1.0;
          }
        ];
      }
      {
        # any single external screen, to the right of the laptop
        profile.name = "one-external";
        profile.outputs = [
          {
            criteria = "eDP-1";
            status = "enable";
            position = "0,0";
            scale = 1.0;
          }
          {
            criteria = "*";
            status = "enable";
            position = "1920,0";
          }
        ];
      }
    ];
  };

}
