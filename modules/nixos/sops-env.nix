# Env files assembled from single sops keys instead of one encrypted blob,
# so every value can be rotated on its own:
#
#   homelab.sopsEnv.listmonk = {
#     sopsFile = ./secrets.enc.yaml;
#     vars = [ "LISTMONK_auth__oidc__client_secret" ];  # key vars.<name>.<VAR>
#     extra = { LISTMONK_db__password = config.sops.placeholder.db; };
#     owner = "listmonk";
#   };
#   → config.sops.templates."listmonk.env".path
#
# `name` (the attribute) is also the map under `vars.` in the sops file unless
# `group` says otherwise; `extra` adds VAR=value lines (values may be other
# sops placeholders).
{ config, lib, ... }:
let
  inherit (lib) mkOption types;
  cfg = config.homelab.sopsEnv;

  secretName = name: var: "sopsEnv/${name}/${var}";
in
{
  options.homelab.sopsEnv = mkOption {
    default = { };
    type = types.attrsOf (
      types.submodule (
        { name, ... }:
        {
          options = {
            sopsFile = mkOption { type = types.path; };
            group = mkOption {
              type = types.str;
              default = name;
              description = "Map under `vars.` in the sops file.";
            };
            vars = mkOption {
              type = types.listOf types.str;
              default = [ ];
            };
            extra = mkOption {
              type = types.attrsOf types.str;
              default = { };
            };
            owner = mkOption {
              type = types.str;
              default = "root";
            };
            restartUnits = mkOption {
              type = types.listOf types.str;
              default = [ ];
            };
          };
        }
      )
    );
  };

  config = {
    sops.secrets = lib.mkMerge (
      lib.mapAttrsToList (
        name: e:
        lib.listToAttrs (
          map (
            var:
            lib.nameValuePair (secretName name var) {
              inherit (e) sopsFile restartUnits;
              key = "vars/${e.group}/${var}";
            }
          ) e.vars
        )
      ) cfg
    );

    sops.templates = lib.mapAttrs' (
      name: e:
      lib.nameValuePair "${name}.env" {
        inherit (e) owner restartUnits;
        content = lib.concatStrings (
          map (var: "${var}=${config.sops.placeholder.${secretName name var}}\n") e.vars
          ++ lib.mapAttrsToList (k: v: "${k}=${v}\n") e.extra
        );
      }
    ) cfg;
  };
}
