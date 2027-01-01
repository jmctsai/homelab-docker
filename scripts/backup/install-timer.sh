#!/usr/bin/env bash
# Schedule appdata.sh nightly on this host with a systemd timer. Safe to run again.
set -euo pipefail

SCRIPT=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/appdata.sh
# 03:00 Vancouver time whatever the host's own time zone is, plus a delay of up to
# 30 minutes that differs per host so they do not all write to the NAS at once.
WHEN=${WHEN:-"*-*-* 03:00:00 America/Vancouver"}

[[ -x $SCRIPT ]] || { echo "ERROR: $SCRIPT is missing" >&2; exit 1; }
systemd-analyze calendar "$WHEN" >/dev/null

cat >/etc/systemd/system/appdata-backup.service <<EOF
[Unit]
Description=Back up /opt/appdata to the NAS
Wants=network-online.target
After=network-online.target

[Service]
Type=oneshot
ExecStart="$SCRIPT"
Nice=10
IOSchedulingClass=idle
TimeoutStartSec=2h
EOF

cat >/etc/systemd/system/appdata-backup.timer <<EOF
[Unit]
Description=Nightly backup of /opt/appdata

[Timer]
OnCalendar=$WHEN
RandomizedDelaySec=30m
FixedRandomDelay=true
Persistent=true

[Install]
WantedBy=timers.target
EOF

systemctl daemon-reload
systemctl enable appdata-backup.timer
systemctl restart appdata-backup.timer
systemctl list-timers appdata-backup.timer --no-pager
