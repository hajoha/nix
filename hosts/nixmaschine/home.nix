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
  ];

}
