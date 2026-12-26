{
  inputs,
  config,
  pkgs,
  ...
}: {
  nixpkgs.config = {
    permittedInsecurePackages = [
      "dotnet-sdk_7"
    ];
  };

  imports = [
    ./hardware-configuration.nix
    inputs.niri.nixosModules.niri
    ../../modules/nixos/dev-vm.nix
    ../../modules/nixos/win11-vm
    #    ./../../modules/nixos/vm.nix
  ];

  users.defaultUserShell = pkgs.zsh;
  environment.shells = with pkgs; [zsh];
  nixpkgs.overlays = [inputs.nur.overlays.default];
  users.users.hajoha = {
    isNormalUser = true;
    description = "hajoha";
    extraGroups = [
      "networkmanager"
      "wheel"
      "kvm"
      "adbusers"
      "librepods"
      "libvirtd"
    ];
  };

  services.flatpak.enable = true;
  # Nautilus: trash, phones (MTP), smb:// / sftp:// locations
  services.gvfs.enable = true;
  # GNOME Disks: partition, format, mount, LUKS, SMART (via udisks2)
  programs.gnome-disks.enable = true;
  services.udisks2.enable = true;
  # No swap partition; compressed RAM swap instead of hard OOM kills
  # (dev-vm + win11-vm are memory hungry)
  zramSwap.enable = true;
  # Network printers/scanners (IPP Everywhere, AirPrint) found via mDNS
  services.avahi = {
    enable = true;
    nssmdns4 = true;
    openFirewall = true;
  };
  # TRIM through LUKS (fstrim runs weekly by default); leaks only which
  # blocks are unused
  boot.initrd.luks.devices."luks-ae2f41e6-cfce-41d3-a52f-fbec23f673c8".allowDiscards = true;
  # Keep the store and the small /boot from filling up
  nix.gc = {
    automatic = true;
    dates = "weekly";
    options = "--delete-older-than 14d";
  };
  nix.optimise.automatic = true;
  boot.loader.systemd-boot.configurationLimit = 10;
  hardware.bluetooth.enable = true;
  services.power-profiles-daemon.enable = true;
  programs.dconf.enable = true;
  services.upower.enable = true;
  environment.pathsToLink = [
    "/share/applications"
    "/share/xdg-desktop-portal"
  ];
  programs.niri.enable = true;
  services.fwupd.enable = true;
  programs.git.enable = true;
  nix.settings.experimental-features = [
    "nix-command"
    "flakes"
  ];
  # Lets hajoha use the caches from flake.nix nixConfig (and copy unsigned
  # paths to/from this machine). Root-equivalent, but hajoha has sudo anyway.
  nix.settings.trusted-users = [
    "root"
    "hajoha"
  ];
  # The same caches system-wide, so root / nixos-rebuild uses them too.
  nix.settings.extra-substituters = [
    "https://noctalia.cachix.org"
    "https://tranquil.cachix.org"
  ];
  nix.settings.extra-trusted-public-keys = [
    "noctalia.cachix.org-1:pCOR47nnMEo5thcxNDtzWpOxNFQsBRglJzxWPp3dkU4="
    "tranquil.cachix.org-1:PoO+mGL6a6LcJiPakMDHN4E218/ei/7v2sxeDtNkSRg="
  ];

  environment.sessionVariables.NIXOS_OZONE_WL = "1";
  boot.loader.systemd-boot.enable = true;
  boot.loader.efi.canTouchEfiVariables = true;
  boot.kernelParams = ["acpi.ec_no_wakeup=1"];
  networking.networkmanager.ensureProfiles.profiles = {
    eduroam = {
      connection = {
        id = "eduroam";
        type = "wifi";
        autoconnect = true;
      };
      wifi = {
        ssid = "eduroam";
        mode = "infrastructure";
      };
      wifi-security = {
        key-mgmt = "wpa-eap";
      };
      "802-1x" = {
        eap = "peap";
        identity = "joh.hackler@tu-berlin.de";
        anonymous-identity = "wlan@tu-berlin.de";
        phase2-auth = "mschapv2";
        ca-cert = "/home/hajoha/.config/cat_installer/ca.pem";
        password-flags = 0; # let NM handle the password securely
      };
    };
    # 40C3 (Chaos Communication Congress) WiFi, settings from
    # https://events.ccc.de/congress/2026/infos/network_dot1x_settings/
    # Public event credentials, not a secret. Use "outboundonly" as
    # identity+password for inbound-firewalled access.
    "40C3" = {
      connection = {
        id = "40C3";
        type = "wifi";
        autoconnect = true;
      };
      wifi = {
        ssid = "40C3";
        mode = "infrastructure";
      };
      wifi-security = {
        key-mgmt = "wpa-eap";
        auth-alg = "open";
      };
      "802-1x" = {
        eap = "ttls;";
        identity = "40C3";
        password = "40C3";
        phase2-auth = "pap";
        altsubject-matches = "DNS:radius.c3noc.net;";
        ca-cert = "${./isrg-root-x1.pem}"; # ISRG Root X1 (Let's Encrypt)
      };
    };
  };
  environment.systemPackages = [
    pkgs.ghostty.terminfo
  ];

  services.printing = {
    enable = true;
    drivers = with pkgs; [hplipWithPlugin];
  };

  programs.librepods.enable = true;

  # Enable hardware scanning (for the scanner portion of the MFP)
  hardware.sane = {
    enable = true;
    extraBackends = [pkgs.hplipWithPlugin];
  };
  networking.hostName = "nixmaschine";
  xdg.portal.extraPortals = [pkgs.xdg-desktop-portal-gtk];
  networking.networkmanager.enable = true;

  networking.firewall = {
    checkReversePath = "loose";
    trustedInterfaces = [config.services.netbird.clients.default.interface];
  };
  time.timeZone = "Europe/Berlin";
  i18n.defaultLocale = "en_US.UTF-8";
  fonts.fontconfig.enable = true;

  fonts.fontconfig.defaultFonts = {
    sansSerif = [
      "DejaVu Sans"
      "Noto Sans"
    ];
    serif = [
      "Noto Serif"
      "DejaVu Serif"
    ];
    monospace = [
      "Fira Code"
      "DejaVu Sans Mono"
    ];
    emoji = ["Noto Color Emoji"];
  };

  fonts.packages = with pkgs; [
    dejavu_fonts # fallback sans-serif
    liberation_ttf # fallback sans-serif / monospace
    noto-fonts # wide Unicode coverage
    noto-fonts-cjk-sans # CJK characters
    noto-fonts-color-emoji # emoji
    twemoji-color-font # optional color emoji
    nerd-fonts.symbols-only # Nerd icons
    nerd-fonts.fira-code # patched Fira Code
    fira-code # monospaced font
  ];

  i18n.extraLocaleSettings = {
    LC_ADDRESS = "de_DE.UTF-8";
    LC_IDENTIFICATION = "de_DE.UTF-8";
    LC_MEASUREMENT = "de_DE.UTF-8";
    LC_MONETARY = "de_DE.UTF-8";
    LC_NAME = "de_DE.UTF-8";
    LC_NUMERIC = "de_DE.UTF-8";
    LC_PAPER = "de_DE.UTF-8";
    LC_TELEPHONE = "de_DE.UTF-8";
    LC_TIME = "de_DE.UTF-8";
  };

  programs.zsh.enable = true;
  services.pulseaudio.enable = false;
  hardware.logitech.wireless.enable = true;
  security.rtkit.enable = true;
  security.polkit.enable = true;

  services.pipewire = {
    enable = true;
    alsa.enable = true;
    alsa.support32Bit = true;
    pulse.enable = true;
  };
  services.greetd = {
    enable = true;
    settings = {
      default_session = {
        command = "${pkgs.tuigreet}/bin/tuigreet --time --cmd niri-session";
        user = "greeter";
      };
    };
  };

  services.dbus.implementation = "dbus";
  nixpkgs.config.allowUnfree = true;
  nixpkgs.config.allowUnfreePredicate = pkg: true;

  system.stateVersion = "24.05"; # Did you read the comment?
  services.xserver.xkb = {
    layout = "us";
    variant = "altgr-intl";
  };
  console.useXkbConfig = true;

  # NetBird, one client with two profiles (run as the user, not sudo):
  #   Home: self-hosted on the homelab, login via Keycloak
  #   VDB:  netbird.services.biokraftstoffverband.de (vdb-infra), setup key
  # Each profile stores its own management URL, so none is set here: an
  # NB_MANAGEMENT_URL in the environment overrides the profile's and sent
  # every login to the homelab. Switch: netbird down; netbird profile select
  # <name>; netbird up. A new profile's first login needs
  #   netbird up --management-url <url> [--setup-key-file <file>]
  services.netbird = {
    enable = true;
    useRoutingFeatures = "client";
    ui.enable = true; # netbird-ui tray, started by niri
    # Lazy connections left peers Idle (no tunnel, traffic didn't wake them;
    # client 0.85, 2026-12-17); `netbird up --enable-lazy-connection=false`
    # is deprecated and does nothing, the environment variable works.
    clients.default.environment.NB_LAZY_CONN = "false";
  };

  # Same `dev-vm` as on the work laptop: `cd ~/git/<repo> && dev-vm claude`.
  # Note home-nix is shared, so the agent can edit the definition of the VM
  # it runs in; changes only apply after you rebuild, so review the diff first.
  programs.dev-vm = {
    enable = true;
    user = "hajoha";
    repos = [
      "/home/hajoha/git/nix"
      "/home/hajoha/git/vdb-infra"
      "/home/hajoha/git/dating"
      "/home/hajoha/git/c3gsm"
      "/home/hajoha/git/omnt"
    ];
  };

  # Windows 11 test VM (modules/nixos/win11-vm): Windows ISO goes to
  # /var/lib/libvirt/images/Win11_x64.iso, then run `win11-install`.
  # After setup has finished: install.enable = false.
  virtualisation.win11-vm = {
    enable = true;
    memory = 6144;
    vcpus = 4;
  };
}
