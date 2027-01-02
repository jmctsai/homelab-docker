# Back up this host's app data to the NAS now
[group('backup')]
backup:
    @scripts/backup/appdata.sh

# Show the next scheduled backup, the last result and the saved backups
[group('backup')]
backup-status:
    #!/usr/bin/env bash
    systemctl list-timers appdata-backup.timer --no-pager
    echo
    journalctl -u appdata-backup.service -n 5 --no-pager
    echo
    ls -lh "/docker/backup/appdata/$(hostname)/"
