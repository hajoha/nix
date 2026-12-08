# niri compositor + alacritty, set up like the work laptop.
# The niri config itself lives in ./niri/config.kdl (plain KDL, copied from the
# work laptop) so both machines can be kept in sync with a diff.
{
  lib,
  pkgs,
  config,
  ...
}:
{
  # niri-flake's home module (pulled in by its NixOS module) writes
  # ~/.config/niri/config.kdl from this string and runs `niri validate` on it.
  programs.niri.config =
    builtins.replaceStrings
      [ "@noctaliaKdl@" "@xwaylandSatellite@" ]
      [ "${config.xdg.configHome}/niri/noctalia.kdl" (lib.getExe pkgs.xwayland-satellite) ]
      (builtins.readFile ./niri/config.kdl);

  home.packages = with pkgs; [
    grim
    slurp
    wl-clipboard
    brightnessctl
    xdg-utils
    libsecret
    playerctl
    cliphist
    flameshot
    nextcloud-client # autostarted: nextcloud --background
  ];

  # Translucent terminal; niri blurs what is behind it. Colors come from
  # noctalia (templates/alacritty.toml -> ~/.config/alacritty/noctalia.toml).
  programs.alacritty = {
    enable = true;
    settings = {
      general = {
        import = [ "${config.xdg.configHome}/alacritty/noctalia.toml" ];
        live_config_reload = true;
      };
      window = {
        opacity = 0.70;
        blur = true;
        padding = {
          x = 12;
          y = 10;
        };
        dynamic_padding = true;
        decorations = "None";
      };
      cursor = {
        style = {
          shape = "Beam";
          blinking = "On";
        };
        unfocused_hollow = true;
      };
    };
  };

  # noctalia does idle lock / screen-off itself (see noctalia/config.toml);
  # hypridle is only kept to lock before suspend (lid close).
  services.hypridle = {
    enable = true;
    settings.general = {
      # No lock_cmd: noctalia itself answers logind's Lock signal.
      before_sleep_cmd = "loginctl lock-session";
      after_sleep_cmd = "niri msg action power-on-monitors";
    };
  };
}
