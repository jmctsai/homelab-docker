# Appdata backup

Backs up `/opt/appdata` and this repo's `.env` files to `/docker/backup/appdata/<hostname>/` on the NAS.
Apps keep running. The newest 7 backups are kept.

Needs root, `python3`, `zstd`, and `/docker` mounted from the NAS. Each host needs a unique hostname.

```sh
~/homelab-docker/scripts/backup/appdata.sh
```

Every running Postgres or MariaDB container, including Uptime Kuma with its built-in MariaDB, is dumped to
`dumps/<container>.sql.zst` in the archive. Its raw data files are left out, because a copy made while the database
runs cannot be trusted. If a dump fails, everything else is still saved, no old backups are removed, and the script
ends with an error.

**Not covered:** data outside `/opt/appdata`, such as photos and media, and MySQL databases, which only cause a
warning.

## Schedule it nightly

```sh
~/homelab-docker/scripts/backup/install-timer.sh
```

Runs between 03:00 and 03:30 Vancouver time, at a fixed offset per host. A run missed while the host was off
starts at the next boot. The timer runs the script from this checkout, so keep the checkout in place.

```sh
systemctl list-timers appdata-backup.timer   # next run
journalctl -u appdata-backup.service -n 20   # last result
systemctl disable --now appdata-backup.timer # stop scheduling
```

## Restore one app

Stop the app, move its current data aside, extract its folder, then start it again. This works for apps started with
`just` and for apps deployed by doco-cd. If an app has more than one container, stop and start all of them:

```sh
docker stop tautulli
mv /opt/appdata/tautulli /opt/appdata/tautulli.old
tar --zstd --numeric-owner -xpf /docker/backup/appdata/<hostname>/<backup>.tar.zst -C /opt appdata/tautulli
docker start tautulli
```

`.env` files of apps deployed by doco-cd are in the backup of `docker-core`, under `appdata/doco-cd/env/<app>/`. Those
of apps in `services/` or `deployments/` are stored under their path in this repo, and so is a `compose.yml`, the name
for a compose file that is kept out of Git.

## Restore a Postgres database

Stop all containers of the app and restore its folder as above, but do not start the whole app yet. Its database
folder is empty in the archive, so Postgres creates a new database when it starts. Use the same Postgres image as
before, start only the database, load the dump, then start the rest:

```sh
docker start paperless-ngx-postgres
tar --zstd -xOf /docker/backup/appdata/<hostname>/<backup>.tar.zst dumps/paperless-ngx-postgres.sql.zst |
    zstd -d | docker exec -i paperless-ngx-postgres psql -U paperless -d postgres
docker start paperless-ngx-redis paperless-ngx-gotenberg paperless-ngx-tika paperless-ngx-webserver
```

Errors that the current user cannot be dropped or already exists are expected. Immich and TimescaleDB (Tracearr)
need extra steps, so follow their own restore guides and use this dump as the source.

## Restore Uptime Kuma

doco-cd deploys this app, so stop and start its container instead of using `docker compose`. Before you start it,
remove the empty database folder. Uptime Kuma only creates a database if that folder does not exist:

```sh
docker stop uptime-kuma
mv /opt/appdata/uptime-kuma /opt/appdata/uptime-kuma.old
tar --zstd --numeric-owner -xpf /docker/backup/appdata/<hostname>/<backup>.tar.zst -C /opt appdata/uptime-kuma
rmdir /opt/appdata/uptime-kuma/data/mariadb
docker start uptime-kuma   # then wait until it is healthy
tar --zstd -xOf /docker/backup/appdata/<hostname>/<backup>.tar.zst dumps/uptime-kuma.sql.zst |
    zstd -d | docker exec -i uptime-kuma mariadb --user=root --socket=/app/data/run/mariadb.sock
docker restart uptime-kuma
```
