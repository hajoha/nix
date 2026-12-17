{
  pkgs,
  config,
  inputs,
  ...
}:
{
  home.packages = with pkgs; [
    ripgrep
    jq
    yq-go
    eza
    fzf
    btop # Generic CLI tools
    zip
    unzip
    p7zip
    ferrishot
    anydesk
    nautilus
    librepods
    vorta
    opencloud-desktop
    _1password-gui
    rustdesk-flutter
    fido2-manage
  ];
}
