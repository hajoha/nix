# noctalia v5 shell, configured like the work laptop.
# ./noctalia/config.toml is the work laptop's ~/.config/noctalia/config.toml
# (plus an idle section); changes made in the settings GUI land in
# ~/.local/state/noctalia/settings.toml and win over it.
{ ... }:
{
  xdg.mimeApps = {
    enable = true;
    defaultApplications = {
      "x-scheme-handler/http" = [ "firefox.desktop" ];
      "x-scheme-handler/https" = [ "firefox.desktop" ];
      "x-scheme-handler/chrome" = [ "firefox.desktop" ];
      "text/html" = [ "firefox.desktop" ];
      "application/x-extension-htm" = [ "firefox.desktop" ];
      "application/x-extension-html" = [ "firefox.desktop" ];
      "application/x-extension-shtml" = [ "firefox.desktop" ];
      "application/xhtml+xml" = [ "firefox.desktop" ];
      "application/x-extension-xhtml" = [ "firefox.desktop" ];
      "application/x-extension-xht" = [ "firefox.desktop" ];
      "x-scheme-handler/mattermost" = [ "mattermost-desktop.desktop" ];
    };
  };

  # Started by niri (spawn-at-startup "noctalia"), not by systemd, same as
  # on the work laptop.
  programs.noctalia = {
    enable = true;
    settings = ./noctalia/config.toml;
  };

  # Local plugin (~/.local/share/noctalia/plugins = Noctalia's built-in
  # "local" source); enabled in config.toml [plugins]. Mod+Z → /git.
  xdg.dataFile."noctalia/plugins/git-projects".source = ./noctalia/plugins/git-projects;

  # Templates noctalia renders from the active palette. The outputs
  # (~/.config/niri/noctalia.kdl, ~/.config/alacritty/noctalia.toml) are
  # written at runtime and are deliberately not managed here.
  xdg.configFile = {
    "noctalia/templates/niri.kdl".source = ./noctalia/templates/niri.kdl;
    "noctalia/templates/alacritty.toml".source = ./noctalia/templates/alacritty.toml;
  };
}
