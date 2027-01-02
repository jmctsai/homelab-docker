# Test that every NAS share on this host responds
[group('nas')]
mounts:
    @scripts/nfs/shares.sh check

# Reconnect one NAS share, for example: just remount /docker
[group('nas')]
remount path:
    @scripts/nfs/shares.sh remount {{quote(path)}}
