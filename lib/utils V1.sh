#!/usr/bin/env bash
# =============================================================================
# Funciones utilitarias compartidas
# =============================================================================

pause() {
    echo ""
    read -rp "    Presiona [Enter] para volver al menú..."
}

check_dependency() {
    local cmd="$1"
    if ! command -v "${cmd}" &>/dev/null; then
        error "Dependencia requerida no encontrada: ${cmd}"
        exit 1
    fi
}

confirm() {
    local message="$1"
    read -rp "    ${message} [s/N]: " response
    [[ "${response,,}" == "s" || "${response,,}" == "si" || "${response,,}" == "y" ]]
}

ensure_dir() {
    local dir="$1"
    if [[ ! -d "${dir}" ]]; then
        mkdir -p "${dir}"
        info "Directorio creado: ${dir}"
    fi
}