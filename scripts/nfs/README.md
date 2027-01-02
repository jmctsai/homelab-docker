# NAS mounts

`mount.sh` mounts the NAS shares listed in `.env` and adds them to `/etc/fstab`, so they come back after a reboot.
The NAS is at `10.123.20.99`, set as `NFS_SERVER` and `CIFS_SERVER` in `.env`.

| Share | Type | Mounted at |
|---|---|---|
| `/volume1/docker` | NFS | `/docker` |
| `media` | CIFS (SMB) | `/media` |

```sh
cd ~/homelab-docker/scripts/nfs
cp .env.template .env   # then fill in CIFS_USERNAME and CIFS_PASSWORD
./mount.sh
```

The script asks what to do: mount, unmount, list or remount. Stop the apps that use a share before you unmount or
remount it.

The CIFS password is saved in `/root/.smbServer`, which only root can read, because every user can read
`/etc/fstab`. If you leave the username and password empty, the script uses the file that is already there.

A share that is already in `/etc/fstab` is left as it is. To apply changed options, choose remount.
