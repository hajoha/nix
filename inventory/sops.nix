# Generates .sops.yaml from the inventory, so who can decrypt what follows
# the same data as everything else:
#
#   services/<svc>/*.enc.yaml        the node's `age` key + its `sopsReaders`
#   services/<svc>/postgres.enc.yaml  ... + nix-postgres   (nodes with db = true)
#   services/<svc>/oidc.enc.yaml      ... + nix-keycloak   (inventory/oidc.nix)
#   hosts/<host>/*.enc.{yaml,json}   that host's key from keys.nix
#   everything else                  admins only
#
# Admin keys (keys.nix) can always decrypt.
#
# Every key exists twice during the post-quantum migration: classic X25519
# (`age`, keys.admins/hosts) and ML-KEM-768 + X25519 (`agePq`,
# keys.adminsPq/hostsPq). With keys.classicAge = false only the pq ones are
# listed, and evaluation fails while any key is still missing its pq twin.
# After flipping it, re-encrypt with a NEW data key (`nix run .#sops-rekey`):
# `sops updatekeys` alone keeps the old data key, which the old, classic
# ciphertexts in git history still unlock.
#
#   nix run .#sops-config     rewrite .sops.yaml
#   nix flake check           fails if .sops.yaml is out of date
#   sops updatekeys <file>    re-encrypt an existing file after a change
{ lib }:
let
  inherit (lib)
    concatMapStrings
    concatStringsSep
    filterAttrs
    mapAttrsToList
    ;
  inherit (import ./default.nix { inherit lib; }) nodes oidcClients;
  keys = import ./keys.nix;
  raw = import ./nodes.nix;
  classic = keys.classicAge or true;

  # recipients are { name, key } so the YAML can say whose key it is.
  # recipientsOf: a key's classic and/or pq recipient, per classicAge.
  recipientsOf =
    name: age: agePq:
    if !classic && age != null && agePq == null then
      throw "inventory: ${name} has no post-quantum age key (agePq / *Pq) but classicAge = false"
    else
      lib.optional (classic && age != null) {
        inherit name;
        key = age;
      }
      ++ lib.optional (agePq != null) {
        name = "${name} (pq)";
        key = agePq;
      };

  # classic and pq attrsets of keys.nix (admins/adminsPq, hosts/hostsPq)
  pairs =
    classicSet: pqSet:
    lib.genAttrs (lib.unique (lib.attrNames classicSet ++ lib.attrNames pqSet)) (
      name: recipientsOf name (classicSet.${name} or null) (pqSet.${name} or null)
    );

  admins = lib.concatLists (lib.attrValues (pairs keys.admins (keys.adminsPq or { })));
  hostKeys = pairs keys.hosts (keys.hostsPq or { });
  ageOf = name: recipientsOf name (raw.${name}.age or null) (raw.${name}.agePq or null);

  rule = regex: recipients: {
    inherit regex;
    recipients = lib.unique (recipients ++ admins);
  };

  withKey = filterAttrs (_: n: (n ? age || n ? agePq) && nodes.${n.name}.service != null) (
    lib.mapAttrs (name: n: n // { inherit name; }) raw
  );

  nodeRules = lib.concatLists (
    mapAttrsToList (
      name: n:
      let
        dir = "services/${nodes.${name}.service}";
        readers = ageOf name ++ lib.concatMap ageOf (n.sopsReaders or [ ]);
      in
      lib.optional (n.db or false) (
        rule "${dir}/postgres\\.enc\\.yaml$" (ageOf "nix-postgres" ++ readers)
      )
      # OIDC client secrets: Keycloak sets them, the service uses them
      ++ lib.optional (lib.any (c: c.node == name && !c.public) (lib.attrValues oidcClients)) (
        rule "${dir}/oidc\\.enc\\.yaml$" (ageOf "nix-keycloak" ++ readers)
      )
      ++ [ (rule "${dir}/.*\\.enc\\.yaml$" readers) ]
    ) withKey
  );

  hostRules = mapAttrsToList (
    host: recipients: rule "hosts/${host}/.*\\.enc\\.(yaml|json)$" recipients
  ) hostKeys;

  fallbackRules = [
    # Any other service file (incl. postgres.enc.yaml of nodes without a key)
    (rule "services/.*/postgres\\.enc\\.yaml$" (ageOf "nix-postgres"))
    (rule "services/.*/oidc\\.enc\\.yaml$" (ageOf "nix-keycloak"))
    (rule ".*\\.enc\\.(yaml|toml|json|env|ini)$" [ ])
  ];

  rules = nodeRules ++ hostRules ++ fallbackRules;

  renderRule = r: ''
    - path_regex: ${r.regex}
      key_groups:
        - age:
    ${concatMapStrings (k: "      - ${k.key} # ${k.name}\n") r.recipients}'';
in
''
  # GENERATED from inventory/ by `nix run .#sops-config` — do not edit.
  # Change inventory/nodes.nix (age, agePq, sopsReaders, db) or inventory/keys.nix.
  creation_rules:
  ${concatStringsSep "" (map renderRule rules)}''
