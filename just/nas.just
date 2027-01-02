# Test that every NAS share on this host responds
[group('nas')]
mounts:
    @scripts/nas/shares.sh check

# Reconnect one NAS share, for example: just remount /docker
[group('nas')]
remount path:
    @scripts/nas/shares.sh remount {{quote(path)}}
