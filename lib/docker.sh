#!/usr/bin/env bash
# =============================================================================
# Helpers para operaciones Docker
# =============================================================================

docker_is_running() {
    docker info &>/dev/null
}

docker_image_exists() {
    local image="$1"
    docker images --format '{{.Repository}}:{{.Tag}}' | grep -q "^${image}$"
}

list_local_images() {
    local pattern="$1"
    docker images --format "{{.Repository}}:{{.Tag}}" | grep "${pattern}" || true
}