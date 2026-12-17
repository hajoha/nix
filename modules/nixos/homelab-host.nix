# Turns every inventory node with a `service` into a NixOS container
# (`containers.<name>`, systemd-nspawn) on this host.
#
# Per container:
#   - its root is a plain directory on the system disk
#     (/var/lib/nixos-containers/<name>); large data lives on the HDD pool as
#     <pool>/containers/<name>/<x>, mounted inside it (hosts/homelab)
#   - an ssh host key in /var/lib/homelab/keys/<name> (generated if missing;
#     its age key is the node's sops recipient)
#   - one macvlan per VLAN interface the node uses (on the host VLAN
#     interface of the same name), see container-base.nix
#   - starts after the containers it `needs` (inventory) are up; a container
#     is up once it has finished booting (--notify-ready), i.e. its own
#     services run. Inside, services wait for the interfaces to have their
#     addresses (container-base.nix).
#
# Hardware and host-specific extras (devices, capabilities, data binds) are
# plain `containers.<name>.*` definitions in hosts/homelab/containers.nix.
#
#   - before it starts, shells into a previous instance that has gone
#     (`nixos-container root-login` left open over a restart) are killed:
#     they keep the old network namespace and its macvlan alive, the new
#     macvlan has the same MAC and cannot come up ("Address already in
#     use"), and the container hangs 5 min waiting for its address
#
#   nixos-container root-login nix-paperless     shell inside
#   systemctl restart container@nix-paperless
#   journalctl -M nix-paperless -u paperless-web
{
  config,
  lib,
  pkgs,
  inputs,
  self,
  inventory,
  params,
  ...
}:
let
  inherit (lib)
    mapAttrs
    mapAttrs'
    nameValuePair
    filterAttrs
    attrNames
    unique
    concatMap
    concatMapStrings
    ;

  pool = params.pool;
  keyRoot = "/var/lib/homelab/keys";

  serviceNodes = filterAttrs (_: n: n.service != null) inventory.nodes;

  # Kills every host-side `nsenter -t <pid>` session (nixos-container
  # root-login) whose target is no longer the process it entered, i.e. whose container instance is gone, together with all
  # processes in that orphaned network namespace (its su/bash children).
  # Live containers and their shells are untouched: there the target's
  # netns is the session's netns.
  killStaleShells = pkgs.writeShellScript "homelab-kill-stale-container-shells" ''
    export PATH=${lib.makeBinPath [ pkgs.procps pkgs.coreutils ]}
    hostns=$(readlink /proc/1/ns/net)
    hostpid=$(readlink /proc/1/ns/pid)
    for p in $(pgrep -x nsenter); do
      # only sessions started on the host (pids below are host pids)
      [ "$(readlink "/proc/$p/ns/pid" 2>/dev/null)" = "$hostpid" ] || continue
      ns=$(readlink "/proc/$p/ns/net" 2>/dev/null) || continue
      [ "$ns" = "$hostns" ] && continue
      # target pid: "-t N", "--target N" or "--target=N"
      t=""; prev=""
      while IFS= read -r -d "" a; do
        case $prev in -t | --target) t=$a ;; esac
        case $a in --target=*) t=''${a#--target=} ;; esac
        prev=$a
      done < "/proc/$p/cmdline"
      [ -n "$t" ] || continue
      [ "$(readlink "/proc/$t/ns/net" 2>/dev/null)" = "$ns" ] && continue
      echo "stale container shell: nsenter $p (target $t gone), killing everything in $ns"
      for q in /proc/[0-9]*; do
        [ "$(readlink "$q/ns/net" 2>/dev/null)" = "$ns" ] && kill -9 "''${q#/proc/}" 2>/dev/null
      done
    done
    exit 0
  '';

  # Flake modules a service needs on top of the shared base.
  extraModules = {
    nix-arr = [ inputs.nixarr.nixosModules.default ];
    nix-tranquil = [ inputs.tranquil.nixosModules.default ];
  };

  vlansOf = node: attrNames (node.networking.interfaces or { });
  usedVlans = unique (concatMap vlansOf (lib.attrValues serviceNodes));

  mkContainer = name: node: {
    autoStart = node.autoStart && params.startContainers;
    # finishing the boot includes waiting for the network and slow
    # services (keycloak, immich); the default 1min kills those
    timeoutStartSec = "10min";
    privateNetwork = true;
    macvlans = vlansOf node;
    specialArgs = { inherit inputs self; };

    bindMounts."/var/lib/ssh-host-key" = {
      hostPath = "${keyRoot}/${name}";
      isReadOnly = true;
    };

    config = {
      imports = [
        ./homelab.nix
        inventory.homelabConfig
        ./container-base.nix
        ../../services/${node.service}/default.nix
        inputs.sops-nix.nixosModules.sops
        {
          networking = node.networking // {
            hostName = name;
          };
          # same version label as the host (containers are evaluated
          # without the flake's nixpkgs revision otherwise)
          system.nixos = {
            inherit (config.system.nixos) versionSuffix revision;
          };
        }
      ]
      ++ (extraModules.${name} or [ ]);
    };
  };
in
{
  assertions =
    map (v: {
      assertion = params.vlans ? ${v};
      message = "hosts/homelab/params.nix: no VLAN id for interface `${v}` (used by a container)";
    }) usedVlans
    ++ concatMap (
      name:
      map (d: {
        assertion = serviceNodes ? ${d} && d != name;
        message = "inventory/nodes.nix: ${name} needs `${d}`, which is not another container";
      }) serviceNodes.${name}.needs
    ) (attrNames serviceNodes);

  containers = mapAttrs mkContainer serviceNodes;

  # One host VLAN interface per network, without an address; containers hang
  # macvlans off it.
  networking.vlans = lib.genAttrs usedVlans (v: {
    id = params.vlans.${v};
    interface = params.trunk;
  });
  networking.interfaces = lib.genAttrs usedVlans (_: { });

  # Host key for every container, before it starts.
  systemd.services = {
    homelab-container-prepare = {
      description = "Create container ssh host keys";
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
      };
      path = [
        pkgs.openssh
        pkgs.age
      ];
      script = ''
        install -d -m 700 ${keyRoot}
      ''
      + concatMapStrings (name: ''
        key=${keyRoot}/${name}/ssh_host_ed25519_key
        if [ ! -e "$key" ]; then
          echo "generating ssh host key for ${name}"
          install -d -m 700 ${keyRoot}/${name}
          ssh-keygen -q -t ed25519 -N "" -C "root@${name}" -f "$key"
        fi
        pq=${keyRoot}/${name}/age-pq.txt
        if [ ! -s "$pq" ]; then
          echo "generating post-quantum age key for ${name}"
          (umask 077 && age-keygen -pq -o "$pq.tmp" 2>/dev/null) && mv "$pq.tmp" "$pq"
        fi
      '') (attrNames serviceNodes);
    };
  }
  // mapAttrs' (
    name: _:
    nameValuePair "container@${name}" (
      let
        deps = map (d: "container@${d}.service") serviceNodes.${name}.needs;
      in
      {
        after = [ "homelab-container-prepare.service" ] ++ deps;
        requires = [ "homelab-container-prepare.service" ];
        wants = deps;
        # "-": never keep a container from starting
        serviceConfig.ExecStartPre = [ "-${killStaleShells}" ];
      }
    )
  ) serviceNodes;

  # Prints the age recipients of the host and of every container, for
  # inventory/keys.nix (hosts / hostsPq .homelab) and nodes.nix (`age`, `agePq`).
  environment.systemPackages = [
    (pkgs.writeShellApplication {
      name = "homelab-age-keys";
      runtimeInputs = [
        pkgs.ssh-to-age
        pkgs.age
      ];
      text = ''
        pq() { if [ -s "$1" ]; then age-keygen -y "$1"; else echo "-"; fi; }
        printf '%-24s %s\n' "host (keys.hosts.homelab)" "$(ssh-to-age < /etc/ssh/ssh_host_ed25519_key.pub)"
        printf '%-24s %s\n' "host (keys.hostsPq.homelab)" "$(pq /var/lib/sops-nix/age-pq.txt)"
        for d in ${keyRoot}/*/; do
          n=$(basename "$d")
          [ -f "$d/ssh_host_ed25519_key.pub" ] || continue
          printf '%-24s age   = %s\n' "$n" "$(ssh-to-age < "$d/ssh_host_ed25519_key.pub")"
          printf '%-24s agePq = %s\n' "" "$(pq "$d/age-pq.txt")"
        done
      '';
    })
  ];

  # Local snapshots of the container data datasets (sanoid prunes them).
  services.sanoid = {
    enable = true;
    datasets."${pool}/containers" = {
      recursive = true;
      autosnap = true;
      autoprune = true;
      hourly = 24;
      daily = 14;
      monthly = 3;
    };
    # 1.7 TB of media with constant download churn: daily only, short.
    datasets."${pool}/containers/nix-arr/data" = {
      autosnap = true;
      autoprune = true;
      hourly = 0;
      daily = 3;
      monthly = 0;
    };
  };
}
