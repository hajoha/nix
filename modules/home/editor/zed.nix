{ pkgs, lib, ... }:
let
  # Zed's auto-downloaded CodeLLDB is a generic Linux binary that doesn't run on
  # NixOS, so point Zed at the nixpkgs build instead.
  codelldb = "${pkgs.vscode-extensions.vadimcn.vscode-lldb}/share/vscode/extensions/vadimcn.vscode-lldb/adapter/codelldb";
in
{

  home.packages = with pkgs; [
    nixd
    nixfmt
  ];
  programs.zed-editor = {
    enable = true;
    mutableUserSettings = false;

    # On Zed's PATH only: language servers, formatters and debuggers
    # (the CLion / PyCharm replacement toolchain).
    extraPackages = with pkgs; [
      # C / C++
      clang-tools # clangd, clang-format, clang-tidy
      cmake
      cmake-language-server
      gdb
      lldb
      # Python
      pyright
      ruff
      (python3.withPackages (ps: [ ps.debugpy ]))
      # Rust
      rust-analyzer
    ];
    # This populates the userSettings "auto_install_extensions"
    extensions = [
      "nix"
      "toml"
      "elixir"
      "make"
      "json"
      "latex"
      "python"
      "typescript"
      "cmake"
      "dockerfile"
      "sql"
    ];

    # JetBrains debugger keys on top of the JetBrains base keymap
    userKeymaps = [
      {
        context = "Editor";
        bindings = {
          "ctrl-f8" = "editor::ToggleBreakpoint";
        };
      }
      {
        bindings = {
          "shift-f9" = "debugger::Start";
          "f9" = "debugger::Continue";
          "f8" = "debugger::StepOver";
          "f7" = "debugger::StepInto";
          "shift-f8" = "debugger::StepOut";
          "ctrl-f2" = "debugger::Stop";
          "ctrl-f5" = "debugger::RerunSession";
        };
      }
    ];

    # Everything inside of these brackets are Zed options
    userSettings = {
      autosave = {
        after_delay = {
          milliseconds = 200;
        };
      };

      agent_servers = {
        "Claude Code" = {
          type = "custom";
          command = "npx";
          args = [
            "-y"
            "@zed-industries/claude-code-acp"
          ];
        };
      };

      node = {
        path = lib.getExe pkgs.nodejs;
        npm_path = lib.getExe' pkgs.nodejs "npm";
      };

      hour_format = "hour24";
      auto_update = false;

      terminal = {
        alternate_scroll = "off";
        blinking = "off";
        copy_on_select = false;
        dock = "bottom";
        detect_venv = {
          on = {
            directories = [
              ".env"
              "env"
              ".venv"
              "venv"
            ];
            activate_script = "default";
          };
        };
        env = {
          TERM = "alacritty";
        };
        font_family = "FiraCode Nerd Font";
        font_features = null;
        font_size = null;
        line_height = "comfortable";
        option_as_meta = false;
        button = false;
        shell = "system";
        # shell = {
        #   program = "zsh";
        # };
        toolbar = {
          title = true;
        };
        working_directory = "current_project_directory";
      };

      lsp = {
        rust-analyzer = {
          binary = {
            # path = lib.getExe pkgs.rust-analyzer;
            path_lookup = true;
          };
        };
        pyright = {
          binary = {
            path_lookup = true;
          };
        };
        ruff = {
          binary = {
            path_lookup = true;
          };
          # Optional: tell Ruff to fix all auto-fixable rules on save
          settings = {
            fixAll = true;
            organizeImports = true;
          };
        };

        clangd = {
          binary = {
            path_lookup = true;
            arguments = [
              "--background-index"
              "--clang-tidy"
              "--header-insertion=iwyu"
              "--completion-style=detailed"
            ];
          };
        };

        nil = {
          binary = {
            path_lookup = true; # Tells Zed to find the 'nil' you just installed
          };
        };
        nix = {
          binary = {
            path_lookup = true;
          };
        };

        elixir-ls = {
          binary = {
            path_lookup = true;
          };
          settings = {
            dialyzerEnabled = true;
          };
        };
      };

      languages = {
        "Elixir" = {
          language_servers = [
            "!lexical"
            "elixir-ls"
            "!next-ls"
          ];
          format_on_save = "on"; # Fixed: simplified to "on"
          formatter = {
            external = {
              command = "mix";
              arguments = [
                "format"
                "--stdin-filename"
                "{buffer_path}"
                "-"
              ];
            };
          };
        };

        "HEEX" = {
          language_servers = [
            "!lexical"
            "elixir-ls"
            "!next-ls"
          ];
          format_on_save = "on"; # Fixed: simplified to "on"
          formatter = {
            external = {
              command = "mix";
              arguments = [
                "format"
                "--stdin-filename"
                "{buffer_path}"
                "-"
              ];
            };
          };
        };
        "Nix" = {
          language_servers = [
            "nixd"
          ];
          format_on_save = "on";
          formatter = {
            external = {
              command = "nixfmt"; # Matches the package added above
            };
          };
        };

        "Python" = {
          language_servers = [
            "pyright"
            "ruff"
            "!pylsp"
          ];
          format_on_save = "on"; # Fixed: simplified to "on"
          formatter = {
            language_server = {
              name = "ruff";
            };
          };
        };
      };

      vim_mode = false;

      # --- Debugger (DAP) ---
      dap = {
        CodeLLDB.binary = codelldb;
      };
      debugger = {
        dock = "bottom";
        save_breakpoints = true;
        button = true;
      };

      # --- JetBrains-like layout ---
      project_panel = {
        dock = "left";
        auto_reveal_entries = true;
        indent_guides.show = "always";
      };
      outline_panel.dock = "right"; # "Structure" tool window
      git_panel.dock = "left";
      gutter = {
        line_numbers = true;
        breakpoints = true;
        runnables = true; # run/debug gutter icons for tests and main()
        folds = true;
      };
      toolbar = {
        breadcrumbs = true;
        quick_actions = true;
      };
      tab_bar.show_nav_history_buttons = true;
      tabs = {
        file_icons = true;
        git_status = true;
        show_diagnostics = "errors";
      };
      inlay_hints = {
        enabled = true; # parameter names / inferred types like JetBrains
        show_type_hints = true;
        show_parameter_hints = true;
      };
      git.inline_blame.enabled = true; # "Annotate" lite
      diagnostics.inline.enabled = true;
      indent_guides.enabled = true;

      # Tell Zed to use direnv and direnv can use a flake.nix environment
      load_direnv = "shell_hook";
      base_keymap = "JetBrains";

      theme = {
        mode = "system";
        light = "One Light";
        dark = "One Dark";
      };

      show_whitespaces = "all";
      ui_font_size = 16;
      buffer_font_size = 16;
    };
  };

}
