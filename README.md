# homelab-docker

Docker Compose files for my homelab, with helper scripts to set up a host, mount the NAS, manage services and
back up app data.

## Layout

| Path | Contents |
|---|---|
| `deployments/<app>/compose.yaml` | Apps deployed by doco-cd |
| `bootstrap/` | doco-cd itself, and the script that installs it once |
| `.doco-cd.yaml` | What doco-cd deploys, and to which host |
| `justfile`, `just/` | Commands for managing services and backups |
| `scripts/` | Host setup, NAS mounts and backups |
| `/opt/appdata/<app>/` (on each host) | App data, not in this repo |

All apps are deployed by doco-cd. Each host has a clone of this repo in `~/homelab-docker`, for backups and scripts.

Every host also runs the Beszel agent, `deployments/beszel-agent`. The hub is `deployments/beszel-hub` on `docker-core`.

**This repo is public.** Keep passwords, tokens and keys in `/opt/appdata/doco-cd/env/<app>/.env` on
`docker-core`, never in this repo.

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

4. Give doco-cd access over SSH, and add the apps for this host to `.doco-cd.yaml`.

5. Schedule nightly backups: see [scripts/backup](scripts/backup/README.md).

## Manage services

Run `just` in this folder to list every command.

```sh
just status              # show running containers
just status all          # show all containers, including stopped ones
just prune               # remove every image that no container uses
just backup              # back up this host now
just backup-status       # show the next backup, the last result and saved backups
```

### Apps outside doco-cd

`just` can also start an app by hand, such as one you are trying out. Put it in `services/<group>/<app>/` and run
`just up <group> <app>`. `down`, `restart`, `update` and `pull` work the same way, and `just logs <app>` follows the logs.
Do not use these for an app that doco-cd deploys.

## Apps deployed by doco-cd

[doco-cd](https://doco.cd) runs on `docker-core` and deploys the apps in `deployments/` when a change reaches
`main`. It reaches other hosts over SSH. To change or update one of these apps, merge a change to its
`compose.yaml`; do not start it by hand.

Images in `deployments/` and `bootstrap/` are pinned to an exact version. Dependabot checks them every week and opens
a PR for each update. Read the release notes before you merge it.

## Where app data goes

Keep app data in `/opt/appdata/<app>/` and use that full path in `compose.yaml`. The nightly backup covers that
folder and this repo's `.env` files, and nothing else. Photos, media and downloads stay on the NAS under `/media`.
