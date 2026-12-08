# Post-quantum age identity for sops-nix: ML-KEM-768 + X25519 hybrid
# (`age-keygen -pq`, recipient `age1pq1…`), next to the classic identity that
# sops-nix derives from the ssh host key (X25519 only).
#
# sops-nix merges both into one identity file, so a file decrypts as long as it
# is encrypted to either key. inventory/keys.nix `classicAge` decides which
# recipients .sops.yaml lists; see inventory/sops.nix for the migration.
#
#   homelab.sopsAgePq.enable = true;
#       host: generate /var/lib/sops-nix/age-pq.txt on first activation
#       (print its recipient with `sops-age-pq-recipient`)
#
#   homelab.sopsAgePq = { enable = true; source = "/path/from/host"; };
#       container: copy the key the host generated (homelab-container-prepare);
#       a missing key only warns, the ssh-derived key keeps working
{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.homelab.sopsAgePq;
  keyFile = lib.escapeShellArg config.sops.age.keyFile;
  # Only ever create the key's directory, never chmod an existing one (the
  # container key once lived directly in /run, and `install -d -m 700 /run`
  # locked every non-root service out of it).
  mkKeyDir = ''
    dir=$(dirname ${keyFile})
    [ -d "$dir" ] || install -d -m 700 "$dir"
  '';
  ageKeygen = lib.getExe' pkgs.age "age-keygen";

  script =
    if cfg.source == null then
      ''
        if [ ! -s ${keyFile} ]; then
          echo "generating post-quantum age key ${config.sops.age.keyFile}"
          ${mkKeyDir}
          (umask 077 && ${ageKeygen} -pq -o ${keyFile}.tmp 2>/dev/null) && mv ${keyFile}.tmp ${keyFile}
        fi
      ''
    else
      ''
        ${mkKeyDir}
        if [ -s ${lib.escapeShellArg cfg.source} ]; then
          install -m 600 ${lib.escapeShellArg cfg.source} ${keyFile}
        else
          echo "warning: no post-quantum age key at ${cfg.source}" >&2
          install -m 600 /dev/null ${keyFile}
        fi
      '';
in
{
  options.homelab.sopsAgePq = {
    enable = lib.mkEnableOption "a post-quantum (ML-KEM) age identity for sops-nix";
    source = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      description = "Copy the identity from here instead of generating one.";
    };
  };

  config = lib.mkIf cfg.enable {
    sops.age.keyFile = lib.mkDefault (
      if cfg.source == null then "/var/lib/sops-nix/age-pq.txt" else "/run/sops-nix-age-pq/key.txt"
    );

    # generateKey orders sops-nix's "generate-age-key" activation step before
    # setupSecrets; replace its (classic) age-keygen with ours.
    sops.age.generateKey = true;
    system.activationScripts.generate-age-key = lib.mkForce (lib.stringAfter [ "specialfs" ] script);
    systemd.services.sops-install-secrets.preStart = lib.mkIf (
      config.sops.useSystemdActivation && config.sops.secrets != { }
    ) script;

    environment.systemPackages = [
      (pkgs.writeShellScriptBin "sops-age-pq-recipient" ''
        exec ${ageKeygen} -y ${keyFile}
      '')
    ];
  };
}
