# Grimmory (books.<domain> via nix-nginx -> nix-arr:6060): the nixpkgs
# services.grimmory module with a local MariaDB. Replaces the Docker
# containers grimmory + grimmory-mariadb.
#
# Grimmory only speaks MariaDB/MySQL (MariaDB JDBC driver, flyway-mysql,
# MySQL-dialect migrations), so no Postgres on nix-postgres.
#
# Same paths as in Docker, mounted into the service only (BindPaths), so the
# library paths stored in the database (/books, /bookdrop/...) stay valid:
#   /app/data  <- /data/media/.state/grimmory/data   (config, covers, caches)
#   /books     <- /data/media/library/books
#   /bookdrop  <- /data/media/downloads/bookdrop
# uid 1000 / group media (169) as in Docker (USER_ID / GROUP_ID), so the
# files Docker wrote keep working without a chown.
#
# OIDC: public PKCE client "grimmory" in Keycloak (inventory/oidc.nix); the
# settings (issuer https://sso.<domain>/realms/<realm>, client ID grimmory,
# no secret) live in Grimmory's admin UI and therefore in its database.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.services.grimmory;
  mysql = config.services.mysql.package;

  stateRoot = "/data/media/.state/grimmory";
  dataDir = "${stateRoot}/data";
  # the old grimmory-mariadb container's /config (linuxserver layout:
  # databases/ is the MariaDB datadir); left untouched as the backup
  oldMariadb = "${stateRoot}/mariadb";
  migrationDir = "/var/lib/grimmory-migration";
in
{
  services.grimmory = {
    enable = true;
    host = "0.0.0.0"; # nix-nginx proxies to <nix-arr>:6060
    port = 6060;
    group = "media";
    stateDir = "/app/data";
    booksDir = "/books";
    bookdropDir = "/bookdrop";
    database = {
      createLocally = true;
      passwordFile = config.sops.secrets.grimmory_db_password.path;
    };
    environment = {
      TZ = "Etc/UTC";
      # sso.<domain> resolves to nix-nginx (10.60.1.17) at home; Grimmory's
      # SSRF filter refuses private addresses for the OIDC provider unless
      # this is set.
      OIDC_ALLOW_UNSAFE_HOSTS = "true";
    };
  };

  users.users.grimmory.uid = 1000;

  systemd.services.grimmory = {
    serviceConfig = {
      BindPaths = [
        "${dataDir}:/app/data"
        "/data/media/library/books:/books"
        "/data/media/downloads/bookdrop:/bookdrop"
      ];
      # Flyway migrations on the first start after an upgrade take a while
      TimeoutStartSec = "10min";
      RestartSec = "10s";
    };
    requires = [ "mysql.service" ];
  };

  # Mount points for the BindPaths above (empty on the container root; the
  # module also lists them in ReadWritePaths, which needs them to exist).
  systemd.tmpfiles.rules = [
    "d /app 0755 root root -"
    "d /app/data 0755 root root -"
    "d /books 0755 root root -"
    "d /bookdrop 0755 root root -"
  ];

  # One-time move of the database out of the Docker MariaDB: start a
  # throwaway mariadbd on a COPY of its datadir (no grant tables, so no
  # password or auth-plugin questions), dump `grimmory`, import it into the
  # local MariaDB. Grimmory requires this unit, so it never starts on an
  # empty database while the old one is still waiting to be imported; if it
  # fails, Grimmory stays down and the old data is untouched.
  # Done when ${migrationDir}/done exists (the dump stays next to it).
  systemd.services.grimmory-migrate = {
    description = "Import Grimmory's database from the old Docker MariaDB";
    requiredBy = [ "grimmory.service" ];
    before = [ "grimmory.service" ];
    requires = [ "mysql.service" ];
    after = [ "mysql.service" ];
    unitConfig.ConditionPathExists = "!${migrationDir}/done";
    path = [
      mysql
      pkgs.coreutils
    ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      StateDirectory = "grimmory-migration";
      # 0711: the throwaway mariadbd (user mysql) has to reach its work dir
      # in here; the dump itself is 0600 (umask below)
      StateDirectoryMode = "0711";
      TimeoutStartSec = "30min";
    };
    script = ''
      set -euo pipefail
      umask 077
      db=${lib.escapeShellArg cfg.database.name}

      if [ -d ${oldMariadb}/databases/"$db" ]; then
        olddata=${oldMariadb}/databases
      elif [ -d ${oldMariadb}/"$db" ]; then
        olddata=${oldMariadb}
      else
        echo "no old Grimmory database under ${oldMariadb}; nothing to migrate"
        touch ${migrationDir}/done
        exit 0
      fi

      tables=$(mariadb -N -B -e "SELECT COUNT(*) FROM information_schema.tables WHERE table_schema = '$db'")
      if [ "$tables" != 0 ]; then
        echo "database $db already has $tables tables; not importing over it" >&2
        echo "(if that is the imported data: touch ${migrationDir}/done)" >&2
        exit 1
      fi

      work=$(mktemp -d ${migrationDir}/work.XXXXXX)
      trap 'mariadb-admin --socket="$work/sock" shutdown 2>/dev/null || true; rm -rf "$work"' EXIT

      echo "copying $olddata"
      cp -a "$olddata" "$work/data"
      chown -R mysql:mysql "$work"

      mariadbd --no-defaults --user=mysql --datadir="$work/data" \
        --socket="$work/sock" --pid-file="$work/pid" --skip-networking \
        --skip-grant-tables --log-error="$work/error.log" &
      for _ in $(seq 120); do
        mariadb-admin --socket="$work/sock" ping >/dev/null 2>&1 && break
        sleep 1
      done
      if ! mariadb-admin --socket="$work/sock" ping >/dev/null 2>&1; then
        echo "temporary mariadbd did not come up:" >&2
        cat "$work/error.log" >&2
        exit 1
      fi

      echo "dumping $db"
      mariadb-dump --socket="$work/sock" --single-transaction --routines --triggers \
        "$db" > ${migrationDir}/grimmory.sql
      mariadb-admin --socket="$work/sock" shutdown

      echo "importing into the local MariaDB"
      mariadb "$db" < ${migrationDir}/grimmory.sql
      echo "imported $(mariadb -N -B -e "SELECT COUNT(*) FROM information_schema.tables WHERE table_schema = '$db'") tables, $(mariadb -N -B -e "SELECT COUNT(*) FROM $db.book" 2>/dev/null || echo '?') books"
      touch ${migrationDir}/done
    '';
  };
}
