# Start all services in a group, or a specific app
[group('services')]
up group app="":
    @scripts/services.sh up {{quote(group)}} {{quote(app)}}

# Stop all services in a group, or a specific app
[group('services')]
down group app="":
    @scripts/services.sh down {{quote(group)}} {{quote(app)}}

# Restart the running apps in a group, or a specific app (down, then up, one app at a time)
[group('services')]
restart group app="":
    @scripts/services.sh restart {{quote(group)}} {{quote(app)}}

# Update the running apps in a group, or a specific app (pull, then recreate only what changed)
[group('services')]
update group app="":
    @scripts/services.sh update {{quote(group)}} {{quote(app)}}

# Pull latest images for a group or specific app (no restart)
[group('services')]
pull group app="":
    @scripts/services.sh pull {{quote(group)}} {{quote(app)}}

# Show containers (just status / just status all)
[group('docker')]
status all="":
    #!/usr/bin/env bash
    if [[ -n "{{all}}" ]]; then
        docker ps -a --format 'table {{{{.Names}}\t{{{{.Status}}\t{{{{.Ports}}'
    else
        docker ps --format 'table {{{{.Names}}\t{{{{.Status}}\t{{{{.Ports}}'
    fi

# Show logs for a specific app
[group('docker')]
logs app:
    @scripts/services.sh logs {{quote(app)}}

# Remove every image that no container uses, including those of stopped and removed apps
[group('docker')]
prune:
    docker image prune -af
