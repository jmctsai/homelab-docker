# Show containers (just status / just status all)
[group('docker')]
status all="":
    #!/usr/bin/env bash
    if [[ -n "{{all}}" ]]; then
        docker ps -a --format 'table {{{{.Names}}\t{{{{.Status}}\t{{{{.Ports}}'
    else
        docker ps --format 'table {{{{.Names}}\t{{{{.Status}}\t{{{{.Ports}}'
    fi

# Show the containers on every host (only on docker-doco)
[group('docker')]
status-all:
    @scripts/status-all.sh

# Follow the logs of a container on this host
[group('docker')]
logs container:
    docker logs --tail 100 -f {{quote(container)}}

# Remove every image that no container uses, including those of stopped and removed apps
[group('docker')]
prune:
    docker image prune -af
