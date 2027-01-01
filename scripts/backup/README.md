# Appdata backup

Backs up `/opt/appdata` and this repo's `.env` files to `/docker/backup/appdata/<hostname>/` on the NAS.
Apps keep running. The newest 7 backups are kept.

Needs root, `python3`, `zstd`, and `/docker` mounted from the NAS. Each host needs a unique hostname.

```sh
~/homelab-docker/scripts/backup/appdata.sh
```

**Not covered:** data outside `/opt/appdata`, and Postgres or MariaDB databases. The script warns when it
finds one of those databases in `/opt/appdata`. Back them up with `pg_dump` or `mariadb-dump`.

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
