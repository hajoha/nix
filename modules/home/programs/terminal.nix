{
  pkgs,
  config,
  ...
}:
{
  # Essential packages for the visual upgrades
  home.packages = with pkgs; [
    fzf
    zoxide
    eza
  ];

  # --- Terminal: Ghostty ---
  programs.ghostty = {
    enable = true;
    enableZshIntegration = true;
    settings = {
      theme = "Catppuccin Mocha";
      font-family = "JetBrainsMono Nerd Font";
      font-size = 11;
      window-padding-x = 10;
      window-padding-y = 10;
      cursor-style = "block";
    };
  };

  programs.starship = {
    enable = true;
    enableZshIntegration = true;
    settings = {
      add_newline = false;
      character = {
        success_symbol = "[➜](bold green)";
        error_symbol = "[➜](bold red)";
      };
      directory = {
        truncation_length = 5;
        truncate_to_repo = true;
      };
    };
  };

  # --- Shell: Zsh ---
  programs.zsh = {
    enable = true;
    enableCompletion = true;
    autosuggestion.enable = true;
    syntaxHighlighting.enable = true;
    shellAliases = {
      ls = "eza --icons --group-directories-first";
      ll = "eza -l --icons --git --group-directories-first";
      la = "eza -a --icons --group-directories-first";
      tree = "eza --tree --icons";
      sudo = "sudo -E "; # The -E flag preserves your environment (including TERM)

      cd = "z"; # Use zoxide jump instead of manual cd
      update = "home-manager switch --flake ~/.config/home-manager#haa";
      ".." = "cd ..";
    };

    history = {
      size = 10000;
      ignoreDups = true;
      path = "${config.xdg.dataHome}/zsh/history";
    };

    oh-my-zsh = {
      enable = true;
      plugins = [
        "git"
        "sudo"
        "fzf"
      ];
      theme = "";
    };

  };

  # --- Smarter Directory Jumping ---
  programs.zoxide = {
    enable = true;
    enableZshIntegration = true;
  };

  programs.wofi = {
    enable = true;
    settings = {
      allow_images = true;
      image_size = 24;
      width = 450;
      height = 500;
      location = "center";
      hide_scroll = true;
      prompt = "Run Applications";
      insensitive = true;
    };
    style = ''
      window {
        font-family: "Geist Mono";
        background-color: #11111b;
        color: #cdd6f4;
      }
      #entry:selected {
        background-color: #313244;
      }
      #img {
        margin-right: 10px;
      }
    '';
  };
}
