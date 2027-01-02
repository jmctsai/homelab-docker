# homelab-docker

Docker Compose files for my homelab, with helper scripts to set up a host, mount the NAS, manage services and
back up app data.

## Layout

| Path | Contents |
|---|---|
| `services/<group>/<app>/compose.yaml` | Apps started by hand with `just` |
| `deployments/<app>/compose.yaml` | Apps deployed by doco-cd |
| `bootstrap/` | doco-cd itself, and the script that installs it once |
| `.doco-cd.yaml` | What doco-cd deploys, and to which host |
| `justfile`, `just/` | Commands for managing services and backups |
| `scripts/` | Host setup, NAS mounts and backups |
| `/opt/appdata/<app>/` (on each host) | App data, not in this repo |

All apps on `docker-core` are deployed by doco-cd. Each other host runs one group, from a clone in `~/homelab-docker`:

| Host | Group |
|---|---|
| `docker-arr` | `arr` |
| `docker-media` | `media` |
| `docker-data` | `data` |
| `docker-downloader` | `download` |

Every host also runs the Beszel agent, `deployments/beszel-agent`. The hub is `deployments/beszel-hub` on `docker-core`.

**This repo is public.** Keep passwords, tokens and keys in `.env` files, which git ignores. For apps deployed by
doco-cd, keep them in `/opt/appdata/doco-cd/env` on `docker-core`.

## Set up a host

1. Install packages, [`just`](https://github.com/casey/just) and shell aliases. This cannot be a `just` recipe,
   because `just` may not be installed yet.

   ```sh
   ~/homelab-docker/scripts/init_environment.sh
   source ~/.bashrc
   ```

2. Apply Git settings. This replaces `~/.gitconfig`.

   ```sh
   cd ~/homelab-docker/scripts/gitconfig
   cp .gitconfig.template .gitconfig   # then fill in your name and email
   ./setup.sh
   ```

3. Mount the NAS: see [scripts/nfs](scripts/nfs/README.md).

4. Start the apps. If an app has a `.env.template`, copy it to `.env` and fill it in first.

   ```sh
   cd ~/homelab-docker
   just up media
   ```

5. Schedule nightly backups: see [scripts/backup](scripts/backup/README.md).

## Manage services

Run `just` in this folder to list every command.

```sh
just up arr              # start every app in the arr group
just up arr sonarr       # start one app
just down media          # stop every app in the media group
just restart arr radarr  # restart one app
just update arr          # pull new images and recreate the running apps that changed
just pull arr            # pull new images without restarting anything
just status              # show running containers
just status all          # show all containers, including stopped ones
just logs sonarr         # follow an app's logs
just prune               # remove every image that no container uses
just backup              # back up this host now
just backup-status       # show the next backup, the last result and saved backups
```

For a whole group, `update` and `restart` skip apps that are not running. Name the app to include it.

## Apps deployed by doco-cd

[doco-cd](https://doco.cd) runs on `docker-core` and deploys the apps in `deployments/` when a change reaches
`main`. It reaches other hosts over SSH. To change or update one of these apps, merge a change to its
`compose.yaml`; do not start it by hand. The `just` commands only cover `services/`.

Images in `deployments/` and `bootstrap/` are pinned to an exact version. Dependabot checks them every week and opens
a PR for each update. Read the release notes before you merge it.

## Where app data goes

Keep app data in `/opt/appdata/<app>/` and use that full path in `compose.yaml`. The nightly backup covers that
folder and this repo's `.env` files, and nothing else. Photos, media and downloads stay on the NAS under `/media`.
