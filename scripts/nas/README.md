# NAS mounts

`mount.sh` mounts the NAS shares listed in `.env` and adds them to `/etc/fstab`, so they come back after a reboot.
The NAS is at `10.123.20.99`, set as `NFS_SERVER` and `CIFS_SERVER` in `.env`.

| Share | Type | Mounted at | Hosts |
|---|---|---|---|
| `/volume1/docker` | NFS | `/docker` | All |
| `media` | CIFS (SMB) | `/media` | All except docker-doco |
| `/volume1/data` | NFS | `/data` | Only data |

## Set up a host or change its options

```sh
cd ~/homelab-docker/scripts/nas
cp .env.template .env   # then fill in CIFS_USERNAME and CIFS_PASSWORD
./mount.sh
```

The script asks what to do: mount, unmount, list or remount. Unmount and remount change nothing if a container or
program still uses one of the shares, so stop those first.

The script only changes the lines of the shares in `.env`, and saves the previous `/etc/fstab` next to it. To apply
changed options to a share that is already mounted, choose remount.

The CIFS password is saved in `/root/.smbServer`, which only root can read, because every user can read
`/etc/fstab`. If you leave the username and password empty, the script uses the file that is already there.

## Check or reconnect a share

```sh
just mounts            # test that every share responds
just remount /docker   # reconnect one share
```

`just remount` first tests that the NAS accepts the connection. If containers use the share, it asks before it stops
them and starts them again, because they would otherwise stay on the old connection.

After you change an NFS rule on the NAS, the share can stop working on every host. Turn NFS off and on in DSM under
**Control Panel > File Services > NFS**, then run `just mounts` on each host.
