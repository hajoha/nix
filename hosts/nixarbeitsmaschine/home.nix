{
  lib,
  config,
  pkgs,
  inputs,
  ...
}:
{
  nixpkgs = {
    overlays = [
      inputs.nur.overlays.default
    ];
    config = {
      allowUnfree = true;
    };
  };

  # Work laptop: base profile only (no desktop, nvf, mail, android).
  imports = [ ../../modules/home/profiles/base.nix ];

  home.stateVersion = "23.11";
  home.packages = [
    (pkgs.callPackage ../../pkgs/scinterface/default.nix { })
  ];
  programs.home-manager = {
    enable = true;
  };

  # flatpak comes from Nix here (modules/home/programs/cli.nix), so the
  # distro's /etc/profile.d/flatpak.sh that adds its exports is missing:
  # .desktop files for launchers (wofi) and the `org.foo.Bar` wrappers on PATH.
  # (NixOS hosts get this from services.flatpak.enable.)
  xdg.systemDirs.data = [
    "${config.xdg.dataHome}/flatpak/exports/share"
    "/var/lib/flatpak/exports/share"
  ];
  home.sessionPath = [
    "${config.xdg.dataHome}/flatpak/exports/bin"
    "/var/lib/flatpak/exports/bin"
  ];
}
