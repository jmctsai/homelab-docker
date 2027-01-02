#!/usr/bin/env bash
# Run a Docker Compose action on a group in services/, or on one app in it.
# Used by the just recipes: services.sh <up|down|restart|update|pull|logs> ...
set -uo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/../services" || exit 1

die() { echo "ERROR: $*" >&2; exit 1; }

has_compose() { [[ -f $1/compose.yaml || -f $1/compose.yml ]]; }

# Name of a container this app wants that another app already has, if any.
# On core, beszel already includes the agent that beszel-agent runs elsewhere.
taken_container() {
    local config project name owner
    config=$(docker compose config 2>/dev/null) || return 1
    project=$(awk '/^name:/ { print $2; exit }' <<<"$config")
    while read -r name; do
        owner=$(docker inspect --format '{{index .Config.Labels "com.docker.compose.project"}}' "$name" 2>/dev/null) || continue
        [[ $owner == "$project" ]] || { echo "$name"; return 0; }
    done < <(awk '$1 == "container_name:" { print $2 }' <<<"$config")
    return 1
}

run_app() {
    local action=$1 whole_group=$2 running taken
    if [[ $whole_group == yes ]]; then
        case $action in
            update | restart)
                running=$(docker compose ps --quiet) || return 1
                [[ -n $running ]] || { echo "    not running, skipped"; return 0; }
                ;;
            up)
                if taken=$(taken_container); then
                    echo "    container $taken belongs to another app, skipped"
                    return 0
                fi
                ;;
        esac
    fi
    case $action in
        up) docker compose up -d ;;
        down) docker compose down ;;
        restart) docker compose down && docker compose up -d ;;
        update) docker compose pull && docker compose up -d --remove-orphans ;;
        pull) docker compose pull ;;
    esac
}

run_group() {
    local action=$1 group=$2 app=$3 whole_group=yes name apps=() failed=()
    [[ -n $group && -d $group ]] || die "no group '$group'. Groups: $(printf '%s ' */)"
    if [[ -n $app ]]; then
        has_compose "$group/$app" || die "no app '$app' in $group"
        apps=("$app")
        whole_group=no
    else
        while read -r name; do
            if has_compose "$group/$name"; then apps+=("$name"); fi
        done < <(find "$group" -mindepth 1 -maxdepth 1 -type d -printf '%f\n' | LC_ALL=C sort)
        ((${#apps[@]})) || die "no apps in $group"
    fi
    for name in "${apps[@]}"; do
        echo "==> $action $group/$name"
        (cd "$group/$name" && run_app "$action" "$whole_group") || failed+=("$name")
    done
    ((${#failed[@]} == 0)) || die "failed: ${failed[*]}"
}

# An exact name wins over a partial one, so "plex" is not "plex-auto-languages".
show_logs() {
    local app=$1 dir exact=() partial=()
    [[ -n $app ]] || die "which app?"
    for dir in */*/; do
        dir=${dir%/}
        has_compose "$dir" || continue
        if [[ ${dir##*/} == "$app" ]]; then
            exact+=("$dir")
        elif [[ ${dir##*/} == *"$app"* ]]; then
            partial+=("$dir")
        fi
    done
    ((${#exact[@]})) || exact=("${partial[@]}")
    case ${#exact[@]} in
        0) die "app '$app' not found" ;;
        1) cd "${exact[0]}" && docker compose logs -f ;;
        *) die "several apps match: ${exact[*]}" ;;
    esac
}

case ${1:-} in
    up | down | restart | update | pull) run_group "$1" "${2:-}" "${3:-}" ;;
    logs) show_logs "${2:-}" ;;
    *) die "usage: services.sh <up|down|restart|update|pull> <group> [app], or services.sh logs <app>" ;;
esac
