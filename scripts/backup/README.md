# Appdata backup

Backs up `/opt/appdata` and this repo's `.env` files to `/docker/backup/appdata/<hostname>/` on the NAS.
Apps keep running. The newest 7 backups are kept.

Needs root, `python3`, `zstd`, and `/docker` mounted from the NAS. Each host needs a unique hostname.

```sh
~/homelab-docker/scripts/backup/appdata.sh
```

Every running Postgres container is dumped to `dumps/<container>.sql.zst` in the archive. Its raw data files are
left out, because a copy made while Postgres runs cannot be trusted. If a dump fails, everything else is still
saved, no old backups are removed, and the script ends with an error.

**Not covered:** data outside `/opt/appdata`, such as photos and media, and MariaDB or MySQL databases, which
only cause a warning.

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

Stop the app, move its current data aside, extract its folder, then start it again:

```sh
cd ~/homelab-docker/services/core/tautulli && docker compose down
mv /opt/appdata/tautulli /opt/appdata/tautulli.old
tar --zstd --numeric-owner -xpf /docker/backup/appdata/<hostname>/<backup>.tar.zst -C /opt appdata/tautulli
docker compose up -d
```

`.env` files are stored in the archive under their path in this repo, such as `services/core/homepage/.env`.

## Restore a Postgres database

Restore the app's folder as above, but do not start the whole app yet. Its database folder is empty in the
archive, so Postgres creates a new database when it starts. Use the same Postgres image as before, start only the
database, load the dump, then start the rest:

```sh
cd ~/homelab-docker/services/data/paperless-ngx
docker compose up -d db   # the database service in compose.yaml
tar --zstd -xOf /docker/backup/appdata/<hostname>/<backup>.tar.zst dumps/paperless-ngx-postgres.sql.zst |
    zstd -d | docker exec -i paperless-ngx-postgres psql -U paperless -d postgres
docker compose up -d
```

Errors that the current user cannot be dropped or already exists are expected. Immich and TimescaleDB (Tracearr)
need extra steps, so follow their own restore guides and use this dump as the source.
