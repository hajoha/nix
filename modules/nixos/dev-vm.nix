# `dev-vm` command: ephemeral microVM for coding agents (see pkgs/dev-vm).
# The VM runs as the user under QEMU with user-mode networking; the host only
# needs /dev/kvm access for that user.
{
  inputs,
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.programs.dev-vm;
  home = config.users.users.${cfg.user}.home;

  devVm = import ../../pkgs/dev-vm {
    inherit (inputs) nixpkgs microvm;
    inherit (cfg)
      user
      uid
      repos
      readOnlyRepos
      sshPort
      vcpu
      mem
      ;
    inherit home;
    hostPkgs = pkgs;
    system = pkgs.stdenv.hostPlatform.system;
  };
in
{
  options.programs.dev-vm = {
    enable = lib.mkEnableOption "the dev-vm microVM for coding agents";

    user = lib.mkOption {
      type = lib.types.str;
      description = "Host user that runs the VM; reused inside it.";
    };

    uid = lib.mkOption {
      type = lib.types.int;
      default = 1000;
      description = "The user's uid (`id -u`); must match so files written in the VM stay theirs.";
    };

    repos = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      description = ''
        The only host directories the VM can see, mounted read-write at the
        same path. After changing them: `dev-vm stop`, then start again.
      '';
    };

    readOnlyRepos = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ ];
      description = "Like repos, but mounted read-only.";
    };

    sshPort = lib.mkOption {
      type = lib.types.port;
      default = 2222;
      description = "Host port (127.0.0.1 only) forwarded to the VM's SSH.";
    };

    vcpu = lib.mkOption {
      type = lib.types.int;
      default = 8;
    };

    mem = lib.mkOption {
      type = lib.types.int;
      default = 4096;
      description = "VM memory in MiB.";
    };
  };

  config = lib.mkIf cfg.enable {
    environment.systemPackages = [ devVm.package ];
    users.users.${cfg.user}.extraGroups = [ "kvm" ];
  };
}
