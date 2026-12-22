#!/usr/bin/env bash
# One-off: move the work laptop (Ubuntu, user haa) from Nix + standalone
# home-manager to plain Ubuntu. Not meant to be committed; delete it after.
#
#   ./leave-nix.sh apps      apt + flatpak replacements for what home-manager installed
#   ./leave-nix.sh configs   turn home-manager's files into plain files, new ~/.zshrc
#   ./leave-nix.sh nix       remove home-manager and Nix itself (asks first)
#
# Run them in this order, each in a NEW terminal after the previous one, and
# check things work before the next. `nix` is last on purpose: dev-vm (Claude
# Code in a microVM) needs Nix on this laptop and stops working after it.
set -euo pipefail

say() { printf '\n\033[1m== %s\033[0m\n' "$*"; }
ask() { read -rp "$1 [y/N] " a; [[ $a == [yY]* ]]; }

apps() {
  say "apt packages"
  sudo apt update
  sudo apt install -y \
    zsh git curl fzf zoxide eza ripgrep jq tmux btop iotop iftop strace ltrace \
    lsof zip unzip p7zip-full xz-utils psmisc usbutils pciutils ethtool lm-sensors \
    openssh-client wireguard-tools gcc make man-db \
    zsh-autosuggestions zsh-syntax-highlighting \
    opensc pcscd libpcsclite1 \
    flatpak ffmpeg poppler-utils nautilus wofi
  # not in every Ubuntu release; skipped with a note if missing
  for p in starship papers; do
    sudo apt install -y "$p" || echo "!! apt has no $p here (starship: curl -sS https://starship.rs/install.sh | sh; papers: use evince)"
  done

  say "flatpak apps (Flathub)"
  flatpak remote-add --if-not-exists flathub https://dl.flathub.org/repo/flathub.flatpakrepo
  flatpak install -y flathub \
    org.blender.Blender org.freecad.FreeCAD org.gimp.GIMP org.inkscape.Inkscape \
    org.videolan.VLC com.obsproject.Studio com.valvesoftware.Steam \
    com.borgbase.Vorta com.rustdesk.RustDesk dev.zed.Zed

  say "oh-my-zsh (plain git checkout; its installer would overwrite ~/.zshrc)"
  [ -d ~/.oh-my-zsh ] || git clone --depth 1 https://github.com/ohmyzsh/ohmyzsh ~/.oh-my-zsh

  cat <<'EOF'

== still by hand (vendor packages, not in apt/Flathub):
  ghostty          sudo snap install ghostty --classic
  1password        https://support.1password.com/install-linux/#debian-or-ubuntu (apt repo)
  anydesk          https://deb.anydesk.com (apt repo)
  scinterface      the Ubuntu .deb inside SCinterface_8_3_13_Ubuntu.zip from pki.fraunhofer.de:
                   sudo apt install ./SCinterface*Ubuntu24.04-x86_64.deb
  opencloud        https://github.com/opencloud-eu/desktop/releases (AppImage)
  uv               curl -LsSf https://astral.sh/uv/install.sh | sh
  yq (mikefarah)   sudo snap install yq
  librepods, ferrishot, fido2-manage: their GitHub releases, if you still use them
EOF
}

configs() {
  say "home-manager files -> plain files"
  for f in .config/ghostty/config .config/starship.toml .config/wofi/config \
           .config/wofi/style.css .config/zed/settings.json .config/opensc/opensc.conf; do
    p=~/$f
    if [ -L "$p" ] && [[ $(readlink -f "$p") == /nix/store/* ]]; then
      cp --remove-destination "$(readlink -f "$p")" "$p" && chmod u+w "$p" && echo "kept $f"
    fi
  done

  say "drop what only made sense with Nix"
  for f in .config/environment.d/10-home-manager.conf .config/systemd/user/tray.target \
           .config/systemd/user/app-com.mitchellh.ghostty.service \
           .config/systemd/user/app-com.mitchellh.ghostty.service.d .local/share/dbus-1/services; do
    p=~/$f
    if [ -L "$p" ] || [ -e "$p" ]; then rm -rf "$p" && echo "removed $f"; fi
  done
  systemctl --user daemon-reload || true

  say "zsh: new ~/.zshrc, old ones saved as *.hm-backup"
  for f in .zshrc .zshenv .zprofile; do
    if [ -e ~/$f ] || [ -L ~/$f ]; then
      cp -L ~/$f ~/$f.hm-backup 2>/dev/null || true
      rm -f ~/$f
    fi
  done
  mkdir -p ~/.local/share/zsh
  cat > ~/.zshrc <<'EOF'
# Plain Ubuntu zsh (was home-manager: modules/home/programs/terminal.nix)
export PATH="$HOME/.local/bin:$PATH"

HISTFILE="$HOME/.local/share/zsh/history"
HISTSIZE=10000
SAVEHIST=10000
setopt HIST_IGNORE_DUPS SHARE_HISTORY

export ZSH="$HOME/.oh-my-zsh"
ZSH_THEME=""
plugins=(git sudo fzf)
[ -r "$ZSH/oh-my-zsh.sh" ] && source "$ZSH/oh-my-zsh.sh"

[ -r /usr/share/zsh-autosuggestions/zsh-autosuggestions.zsh ] &&
  source /usr/share/zsh-autosuggestions/zsh-autosuggestions.zsh
command -v starship >/dev/null && eval "$(starship init zsh)"
command -v zoxide >/dev/null && eval "$(zoxide init zsh)"

alias ls='eza --icons --group-directories-first'
alias ll='eza -l --icons --git --group-directories-first'
alias la='eza -a --icons --group-directories-first'
alias tree='eza --tree --icons'
alias sudo='sudo -E '
alias cd='z'
alias ..='cd ..'

# must come last
[ -r /usr/share/zsh-syntax-highlighting/zsh-syntax-highlighting.zsh ] &&
  source /usr/share/zsh-syntax-highlighting/zsh-syntax-highlighting.zsh
EOF
  echo "done; open a new terminal and check it before running: $0 nix"
}

nix_remove() {
  say "Session files pointing into /nix"
  for s in /usr/share/wayland-sessions/*.desktop; do
    if grep -q '/nix/' "$s"; then
      echo "$s:"; grep '^Exec' "$s"
      ask "remove $s?" && sudo rm "$s"
    fi
  done

  say "home-manager"
  # its packages + generations only; the files it managed were replaced by
  # `configs` already. Other things in your Nix profile (dev-vm?) stay.
  nix profile remove home-manager-path 2>/dev/null || nix-env -e home-manager-path 2>/dev/null || true
  rm -rf ~/.local/state/home-manager ~/.local/state/nix/profiles/home-manager*

  say "Nix itself"
  echo "dev-vm (Claude Code microVM) needs Nix and stops working after this."
  ask "uninstall Nix now?" || { echo "skipped; Nix stays"; return; }
  rm -rf ~/.local/state/nix ~/.nix-profile ~/.nix-defexpr ~/.nix-channels ~/.cache/nix
  if [ -x /nix/nix-installer ]; then
    sudo /nix/nix-installer uninstall
  else
    # official multi-user installer (https://nix.dev/manual/nix/latest/installation/uninstall)
    sudo systemctl disable --now nix-daemon.service nix-daemon.socket 2>/dev/null || true
    sudo rm -f /etc/systemd/system/nix-daemon.{service,socket} /etc/tmpfiles.d/nix-daemon.conf
    sudo systemctl daemon-reload
    for f in /etc/bash.bashrc /etc/zsh/zshrc /etc/profile.d/nix.sh /etc/bashrc /etc/zshrc; do
      [ -e "$f.backup-before-nix" ] && sudo mv "$f.backup-before-nix" "$f"
    done
    sudo rm -f /etc/profile.d/nix.sh
    sudo rm -rf /etc/nix /nix /root/.nix-profile /root/.nix-defexpr /root/.nix-channels /root/.cache/nix
    for i in $(seq 1 32); do sudo userdel "nixbld$i" 2>/dev/null || true; done
    sudo groupdel nixbld 2>/dev/null || true
  fi
  echo "Nix removed. Log out and back in (choose the plain 'niri' session in GDM)."
}

case "${1:-}" in
  apps) apps ;;
  configs) configs ;;
  nix) nix_remove ;;
  *) sed -n '2,12p' "$0"; exit 1 ;;
esac
