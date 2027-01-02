# homelab-docker

Docker Compose files for my homelab, with helper scripts to set up a host, mount the NAS and back up app data.

## Layout

| Path | Contents |
|---|---|
| `deployments/<app>/compose.yaml` | Apps deployed by doco-cd |
| `bootstrap/` | doco-cd itself, and the script that installs it once |
| `.doco-cd.yaml` | What doco-cd deploys, and to which host |
| `justfile`, `just/` | Commands for containers, backups and NAS shares |
| `scripts/` | Host setup, NAS mounts and backups |
| `/opt/appdata/<app>/` (on each host) | App data, not in this repo |

All apps are deployed by doco-cd. Each host has a clone of this repo in `~/homelab-docker`, for backups and scripts.

Every host also runs the Beszel agent, `deployments/beszel-agent`. The hub is `deployments/beszel-hub` on `docker-core`.

**This repo is public.** Keep passwords, tokens and keys in `/opt/appdata/doco-cd/env/<app>/.env` on
`docker-doco`, never in this repo.

## Set up a host

1. Install packages, [`just`](https://github.com/casey/just) and shell aliases. This cannot be a `just` recipe,
   because `just` may not be installed yet.

   ```sh
   ~/homelab-docker/scripts/init/environment.sh
   source ~/.bashrc
   ```

2. Apply Git settings. This replaces `~/.gitconfig`.

   ```sh
   cd ~/homelab-docker/scripts/init/gitconfig
   cp .gitconfig.template .gitconfig   # then fill in your name and email
   ./setup.sh
   ```

3. Mount the NAS: see [scripts/nas](scripts/nas/README.md).

4. Give doco-cd access over SSH, and add the apps for this host to `.doco-cd.yaml`.

5. Schedule nightly backups: see [scripts/backup](scripts/backup/README.md).

## Commands

Run `just` in this folder to list every command.

```sh
just status              # show running containers
just status all          # show all containers, including stopped ones
just status-all          # show the containers on every host (only on docker-doco)
just logs sonarr         # follow a container's logs
just prune               # remove every image that no container uses
just backup              # back up this host now
just backup-status       # show the next backup, the last result and saved backups
just mounts              # test that every NAS share on this host responds
just remount /docker     # reconnect one NAS share
```

## Apps deployed by doco-cd

[doco-cd](https://doco.cd) runs on `docker-doco` and deploys the apps in `deployments/` when a change reaches
`main`. It reaches other hosts over SSH. To change or update one of these apps, merge a change to its
`compose.yaml`; do not start it by hand.

Images in `deployments/` and `bootstrap/` are pinned to an exact version. Dependabot checks them every week and opens
a PR for each update. Read the release notes before you merge it.

### Apps outside doco-cd

To run an app by hand and keep it out of Git, put it in `deployments/<app>/` on its host and name the compose file
`compose.yml`. Git ignores that name, and the nightly backup saves it with its `.env`. Start and stop it in that folder
with `docker compose up -d` and `docker compose stop`.

## Where app data goes

Keep app data in `/opt/appdata/<app>/` and use that full path in `compose.yaml`. The nightly backup covers that
folder and this repo's `.env` files, and nothing else. Photos stay on the NAS in
`/data/photos`, and media and downloads in `/media`.
