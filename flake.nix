{
  description = "Homelab: NixOS host with service containers, plus workstations";
  nixConfig = {
    extra-substituters = [
      "https://noctalia.cachix.org"
      "https://cache.nixos.org"
      "https://tranquil.cachix.org"
    ];
    extra-trusted-public-keys = [
      "noctalia.cachix.org-1:pCOR47nnMEo5thcxNDtzWpOxNFQsBRglJzxWPp3dkU4="
      "cache.nixos.org-1:6NCHdD59X431o0gWypbMrAURkbJ16ZPMQFGspcDShjY="
      "tranquil.cachix.org-1:PoO+mGL6a6LcJiPakMDHN4E218/ei/7v2sxeDtNkSRg="
    ];
  };

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
    nixpkgs-sure = {
      type = "github";
      owner = "pjrm";
      repo = "nixpkgs";
      rev = "c7f1c6b2aedf787659fe5eba497e03f79c50e3cd";
    };
    deploy-rs = {
      url = "github:serokell/deploy-rs";
    };
    nixpkgs-freecad.url = "github:NixOS/nixpkgs/nixos-26.05";
    nur.url = "github:nix-community/NUR";
    nixgl.url = "github:nix-community/nixGL";
    nvf = {
      url = "github:notashelf/nvf";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    home-manager = {
      url = "github:nix-community/home-manager";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    sops-nix = {
      url = "github:Mic92/sops-nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    disko = {
      url = "github:nix-community/disko";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    openwrt-imagebuilder.url = "github:astro/nix-openwrt-imagebuilder";
    old-nixpkgs = {
      type = "github";
      owner = "NixOS";
      repo = "nixpkgs";
      rev = "f294325aed382b66c7a188482101b0f336d1d7db";
    };
    # noctalia v5 (C++ shell, `noctalia msg`, config.toml), same as the work laptop.
    noctalia = {
      url = "github:noctalia-dev/noctalia";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    # dev-vm on nixmaschine (modules/nixos/dev-vm.nix).
    microvm = {
      url = "github:microvm-nix/microvm.nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    niri.url = "github:epireyn/niri-flake";
    niri.inputs.nixpkgs.follows = "nixpkgs";

    nixarr.url = "github:nix-media-server/nixarr";
    # nixarr.inputs.nixpkgs.follows = "nixpkgs";

    # Tranquil PDS (atproto Personal Data Server).
    # Pinned to a release tag: this is your identity server, track releases
    # rather than main. Bump the tag + `nix flake update tranquil` to upgrade.
    # No `inputs.nixpkgs.follows` on purpose: keeping upstream's nixpkgs pin
    # means the store paths match tranquil.cachix.org, so the Rust build is
    # substituted instead of compiled locally.
    tranquil.url = "git+https://tangled.org/tranquil.farm/tranquil-pds?ref=refs/tags/v0.7.1";
  };

  outputs =
    { self, nixpkgs, ... }@inputs:
    let
      system = "x86_64-linux";
      inherit (nixpkgs) lib;
      pkgs = nixpkgs.legacyPackages.${system};

      inventory = import ./inventory { inherit lib; };

      # deploy-rs from nixpkgs' cache instead of building it from the input
      deployPkgs = import nixpkgs {
        inherit system;
        overlays = [
          inputs.deploy-rs.overlays.default
          (final: prev: {
            deploy-rs = {
              inherit (pkgs) deploy-rs;
              lib = prev.deploy-rs.lib;
            };
          })
        ];
      };
      deployLib = deployPkgs.deploy-rs.lib;

      homelab = import ./flake/homelab.nix {
        inherit
          self
          inputs
          inventory
          deployLib
          ;
      };
      hosts = import ./flake/hosts.nix { inherit inputs inventory pkgs; };

      # .sops.yaml is generated from the inventory (see inventory/sops.nix).
      sopsYaml = pkgs.writeText "sops.yaml" (import ./inventory/sops.nix { inherit lib; });
    in
    {
      nixosModules.ssh-client = import ./modules/nixos/ssh-client.nix;

      nixosConfigurations = hosts.nixosConfigurations // {
        homelab = homelab.nixosConfiguration;
      };
      inherit (hosts) homeConfigurations;

      deploy.nodes.homelab = homelab.deployNode;
      # The VPS: root login is off, so deploy-rs logs in as mng and asks for
      # its sudo password (interactiveSudo). Built here, then copied over
      # (mng is a trusted nix user, hosts/hetzner-vps-01/configuration.nix).
      # Same address as the WireGuard endpoint in hosts/hetzner-vps-01/wg-peer.sh.
      deploy.nodes.hetzner-vps-01 = {
        hostname = "89.167.0.183";
        sshUser = "mng";
        interactiveSudo = true;
        remoteBuild = false;
        magicRollback = true;
        autoRollback = true;
        profiles.system = {
          user = "root";
          path = deployLib.activate.nixos self.nixosConfigurations.hetzner-vps-01;
        };
      };

      # One container's system, e.g. `nix build .#containers.nix-paperless`
      legacyPackages.${system}.containers = lib.mapAttrs (
        _: c: c.config.system.build.toplevel
      ) self.nixosConfigurations.homelab.config.containers;
      # No deploy-rs deployChecks: both (deploy-schema via toJSON, and
      # deploy-activate) depend on the whole homelab system, so
      # `nix flake check` -- which `deploy` runs first -- would build it all
      # locally despite remoteBuild = true.
      checks.${system}.sops-config = pkgs.runCommand "sops-config-up-to-date" { } ''
        if ! diff -u ${./.sops.yaml} ${sopsYaml}; then
          echo ".sops.yaml is out of date, run: nix run .#sops-config" >&2
          exit 1
        fi
        touch $out
      '';

      apps.${system} = {
        # Regenerate .sops.yaml from the inventory (run from the repo root).
        sops-config = {
          type = "app";
          program = "${pkgs.writeShellScript "sops-config" ''
            cp --no-preserve=mode ${sopsYaml} .sops.yaml
            echo "wrote .sops.yaml; re-encrypt changed files with: sops updatekeys <file>"
          ''}";
          meta.description = "Regenerate .sops.yaml from the inventory";
        };

        # Pin every images.json entry to its tag's current digest; see the
        # header of flake/update-images.sh. `-- --bump` also moves version tags.
        update-images = {
          type = "app";
          program = lib.getExe (
            pkgs.writeShellApplication {
              name = "update-images";
              runtimeInputs = with pkgs; [
                curl
                jq
                git
                gnused
                coreutils
              ];
              text = builtins.readFile ./flake/update-images.sh;
            }
          );
          meta.description = "Pin OCI container images to their current digests";
        };

        # Pin the Music Assistant release wheel (app_secrets.json) to the
        # version nixpkgs builds; see flake/update-ma-wheel.sh.
        update-ma-wheel = {
          type = "app";
          program = lib.getExe (
            pkgs.writeShellApplication {
              name = "update-ma-wheel";
              runtimeInputs = with pkgs; [
                jq
                git
              ];
              text = builtins.readFile ./flake/update-ma-wheel.sh;
            }
          );
          meta.description = "Pin the Music Assistant wheel to the nixpkgs version";
        };

        # Re-encrypt every sops file to the current .sops.yaml recipients AND a
        # fresh data key. updatekeys alone keeps the old data key, so old
        # ciphertexts in git history (e.g. to classic X25519 keys) would still
        # unlock the new files. Needs an admin identity that can decrypt all.
        sops-rekey = {
          type = "app";
          program = lib.getExe (
            pkgs.writeShellApplication {
              name = "sops-rekey";
              runtimeInputs = with pkgs; [
                sops
                git
              ];
              text = ''
                [ -f .sops.yaml ] || { echo "run this from the repo root" >&2; exit 1; }
                nix run .#sops-config >/dev/null
                git ls-files -z | grep -zE '\.enc\.(yaml|toml|json|env|ini)$' |
                  while IFS= read -r -d "" f; do
                    echo "== $f"
                    sops updatekeys --yes "$f"
                    sops rotate --in-place "$f"
                  done
                echo "done; review with git diff, then commit and deploy"
              '';
            }
          );
          meta.description = "Re-encrypt all sops files to .sops.yaml with new data keys";
        };

        # New values for every secret this repo can change alone; see the
        # header of flake/sops-rotate.sh. Dry run unless `-- --apply`.
        sops-rotate = {
          type = "app";
          program = lib.getExe (
            pkgs.writeShellApplication {
              name = "sops-rotate";
              runtimeInputs = with pkgs; [
                sops
                jq
                openssl
                coreutils
                git
              ];
              runtimeEnv = {
                OIDC_CLIENTS = pkgs.writeText "oidc-clients.json" (builtins.toJSON inventory.oidcClients);
                SOPS_YAML = sopsYaml;
              };
              text = builtins.readFile ./flake/sops-rotate.sh;
            }
          );
          meta.description = "Rotate every secret that needs no third party";
        };

        # One-off: whole env files stored as one sops value -> one sops key per
        # variable, under `vars.<name>.<VAR>` in the same file. The old blob
        # stays until the Nix side builds the env file from the single keys.
        # Prints only variable names, never values.
        sops-split-env = {
          type = "app";
          program = lib.getExe (
            pkgs.writeShellApplication {
              name = "sops-split-env";
              runtimeInputs = with pkgs; [
                sops
                jq
              ];
              text = ''
                [ -f .sops.yaml ] || { echo "run this from the repo root" >&2; exit 1; }
                # file | sops path of the blob | name under vars.
                blobs='
                services/listmonk/secrets.enc.yaml|["listmonk-env"]|listmonk-env
                services/sure/secrets.enc.yaml|["sure-env"]|sure-env
                services/sure/secrets.enc.yaml|["ing-sync-env"]|ing-sync-env
                services/opencloud/secrets.enc.yaml|["opencloud-env"]|opencloud-env
                services/hedgedoc/secrets.enc.yaml|["env"]|env
                services/keycloak/secrets.enc.yaml|["keycloak-env"]|keycloak-env
                services/paperless/secrets.enc.yaml|["paperless-creds"]["env"]|paperless-env
                services/nginx/secrets.enc.yaml|["acme-inwx-env"]|acme-inwx-env
                '
                while IFS='|' read -r file path name; do
                  file=$(echo "$file" | xargs)
                  [ -n "$file" ] || continue
                  echo "== $file $path -> vars.$name"
                  plain=$(sops decrypt --extract "$path" "$file")

                  # every non-empty, non-comment line must be VAR=value
                  ok=1
                  while IFS= read -r line; do
                    case "$line" in "" | "#"*) continue ;; esac
                    line=''${line#export }
                    if ! [[ $line =~ ^[A-Za-z_][A-Za-z0-9_]*= ]]; then
                      echo "  a line is not VAR=value (multi-line value?), blob left as is" >&2
                      ok=0
                      break
                    fi
                  done <<< "$plain"
                  [ "$ok" = 1 ] || continue

                  while IFS= read -r line; do
                    case "$line" in "" | "#"*) continue ;; esac
                    line=''${line#export }
                    var=''${line%%=*}
                    val=''${line#*=}
                    # one pair of surrounding quotes, as systemd strips them
                    if [[ $val =~ ^\"(.*)\"$ ]] || [[ $val =~ ^\'(.*)\'$ ]]; then
                      val=''${BASH_REMATCH[1]}
                    fi
                    sops set "$file" "[\"vars\"][\"$name\"][\"$var\"]" "$(printf '%s' "$val" | jq -Rs .)"
                    echo "  $var"
                  done <<< "$plain"
                done <<< "$blobs"
                echo
                echo "done. Paste the output above (names only) back to Claude."
              '';
            }
          );
          meta.description = "Split env-file sops values into one key per variable";
        };

        # Keys (= sops identities) for a new homelab container, made here
        # instead of on the host: the ssh host key (classic `age`) into
        # hosts/homelab/container-keys.enc.json and a post-quantum age key
        # (`agePq`) into hosts/homelab/container-pq-keys.enc.json; both
        # recipients go into inventory/nodes.nix. Resumable: a key already in
        # its file is kept and only its recipient is (re)written.
        #   nix run .#new-node-key nix-foo
        new-node-key = {
          type = "app";
          program = lib.getExe (
            pkgs.writeShellApplication {
              name = "new-node-key";
              runtimeInputs = with pkgs; [
                sops
                age
                openssh
                ssh-to-age
                jq
                gawk
                coreutils
                git
              ];
              text = ''
                node=''${1:?usage: nix run .#new-node-key <node>}
                file=hosts/homelab/container-keys.enc.json
                pqfile=hosts/homelab/container-pq-keys.enc.json
                nodes=inventory/nodes.nix
                [ -f "$nodes" ] || { echo "run this from the repo root" >&2; exit 1; }
                grep -qx "  $node = {" "$nodes" ||
                  { echo "no node '$node' in $nodes, add it first" >&2; exit 1; }

                # creation rules must be current before encrypting (the rule for
                # hosts/homelab/ does not depend on this node, so a node that is
                # only half added does not matter here)
                nix run .#sops-config >/dev/null ||
                  echo "note: sops-config failed (node without agePq yet?), continuing" >&2

                tmp=$(mktemp -d -p "''${XDG_RUNTIME_DIR:-/tmp}")
                trap 'rm -rf "$tmp"' EXIT
                umask 077

                has() { [ -f "$1" ] && jq -e --arg n "$node" 'has($n)' "$1" >/dev/null; }
                # store file $2 as the node's entry in the sops JSON file $1
                store() {
                  if [ -f "$1" ]; then
                    sops set "$1" "[\"$node\"]" "$(jq -Rs . < "$2")"
                  else
                    jq -n --arg n "$node" --rawfile k "$2" '{($n): $k}' > "$tmp/plain.json"
                    sops encrypt --filename-override "$1" "$tmp/plain.json" > "$tmp/enc.json"
                    install -m 644 "$tmp/enc.json" "$1"
                    rm -f "$tmp/plain.json"
                  fi
                  git add "$1"
                }
                # <attr> = "<value>"; in the node's block (replace or add)
                setattr() {
                  awk -v n="$node" -v k="$1" -v v="$2" '
                    $0 == "  " n " = {" { inblock = 1; print; next }
                    inblock && $0 ~ ("^    " k " = ") { print "    " k " = \"" v "\";"; done = 1; next }
                    inblock && $0 == "  };" { if (!done) print "    " k " = \"" v "\";"; inblock = 0 }
                    { print }
                  ' "$nodes" > "$tmp/nodes.nix"
                  cat "$tmp/nodes.nix" > "$nodes"
                }

                if has "$file"; then
                  echo "$node: ssh key already in $file, keeping it"
                  sops decrypt --extract "[\"$node\"]" "$file" > "$tmp/key"
                  ssh-keygen -y -f "$tmp/key" > "$tmp/key.pub"
                else
                  ssh-keygen -q -t ed25519 -N "" -C "root@$node" -f "$tmp/key"
                  store "$file" "$tmp/key"
                fi
                age=$(ssh-to-age < "$tmp/key.pub")

                if has "$pqfile"; then
                  echo "$node: post-quantum key already in $pqfile, keeping it"
                  agePq=$(sops decrypt --extract "[\"$node\"]" "$pqfile" | age-keygen -y)
                else
                  age-keygen -pq -o "$tmp/pq" 2>/dev/null
                  store "$pqfile" "$tmp/pq"
                  agePq=$(age-keygen -y "$tmp/pq")
                fi

                setattr age "$age"
                setattr agePq "$agePq"

                nix run .#sops-config
                echo
                echo "$node: age = $age"
                echo "next: create its secrets (sops services/<svc>/secrets.enc.yaml), deploy"
              '';
            }
          );
          meta.description = "Ssh host key + age key for a new homelab container";
        };
      };

      formatter.${system} = pkgs.nixfmt;

      devShells.${system}.default = pkgs.mkShell {
        packages = with pkgs; [
          sops
          age
          ssh-to-age
          nixos-rebuild
          pkgs.deploy-rs
          # WireGuard peers of hetzner-vps-01: wg-peer list|add|conf|qr
          (writeShellApplication {
            name = "wg-peer";
            runtimeInputs = [
              sops
              wireguard-tools
              jq
              qrencode
              git
              coreutils
            ];
            text = builtins.readFile ./hosts/hetzner-vps-01/wg-peer.sh;
          })
        ];
      };
    };
}
