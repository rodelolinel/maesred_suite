#!/usr/bin/env bash
# =============================================================================
# Funciones utilitarias compartidas
# =============================================================================

# =============================================================================
# Variables globales compartidas por todos los módulos
# =============================================================================
# NOTA: Estas variables se declaran UNA SOLA VEZ aquí.
# Los módulos NO deben redeclararlas con `local` ni `readonly`.

# ─── Directorio base de la plataforma ───
export PLATFORM_DIR="${PLATFORM_DIR:-/home/maesred/plataforma/frappe}"
export GITOPS_DIR="${GITOPS_DIR:-${PLATFORM_DIR}/gitops}"
export BUILD_DIR="${BUILD_DIR:-${PLATFORM_DIR}/build}"
export BACKUPS_DIR="${BACKUPS_DIR:-${PLATFORM_DIR}/backups}"
export APPS_DIR="${APPS_DIR:-${PLATFORM_DIR}/apps}"
export SITES_DIR="${SITES_DIR:-${PLATFORM_DIR}/sites}"
export LOGS_DIR="${LOGS_DIR:-${PLATFORM_DIR}/logs}"

# Compatibilidad con módulos antiguos que usan BACKUP_BASE_DIR
export BACKUP_BASE_DIR="${BACKUP_BASE_DIR:-$BACKUPS_DIR}"

# Archivo que registra el sitio activo
export ACTIVE_SITE_FILE="${ACTIVE_SITE_FILE:-${GITOPS_DIR}/active_site.txt}"

# Compose generado
export COMPOSE_FILE="${COMPOSE_FILE:-$GITOPS_DIR/erpnext.yaml}"

# Asegurar que existen los directorios base
mkdir -p "$GITOPS_DIR" "$BUILD_DIR" "$BACKUPS_DIR" "$APPS_DIR" "$SITES_DIR" "$LOGS_DIR" 2>/dev/null || true

# ─── Pausa la ejecución ───
pause() {
    echo ""
    read -rp "    Presiona [Enter] para volver al menú..."
}

# ─── Verifica que un comando exista ───
check_dependency() {
    local cmd="$1"
    if [[ -z "$cmd" ]]; then
        error "check_dependency: se requiere el nombre del comando"
        return 1
    fi
    if ! command -v "${cmd}" &>/dev/null; then
        error "Dependencia requerida no encontrada: ${cmd}"
        exit 1
    fi
}

# ─── Pide confirmación al usuario ───
confirm() {
    local message="$1"
    if [[ -z "$message" ]]; then
        error "confirm: se requiere un mensaje"
        return 1
    fi
    read -rp "    ${message} [s/N]: " response
    local normalized
    normalized=$(echo "${response,,}" | tr -d '[:space:]' | sed 's/í/i/g')

    [[ "$normalized" == "s" || "$normalized" == "si" || \
       "$normalized" == "y" || "$normalized" == "yes" || \
       "$normalized" == "ok" ]]
}

# ─── Crea directorio si no existe ───
ensure_dir() {
    local dir="$1"
    if [[ -z "$dir" ]]; then
        error "ensure_dir: se requiere la ruta del directorio"
        return 1
    fi
    if [[ ! -d "${dir}" ]]; then
        mkdir -p "${dir}"
        info "Directorio creado: ${dir}"
    fi
}

# =============================================================================
# SITIO ACTIVO
# =============================================================================

# ─── Devuelve el nombre del sitio activo ───
# Orden de búsqueda:
#   1) $ACTIVE_SITE_FILE si existe y no está vacío
#   2) Autodetección: el único sitio real en /sites/ (excluyendo archivos del sistema)
# Devuelve cadena vacía si no encuentra ninguno.
get_active_site() {
    # 1) Desde archivo de config
    if [[ -f "$ACTIVE_SITE_FILE" ]] && [[ -s "$ACTIVE_SITE_FILE" ]]; then
        local site
        site=$(head -1 "$ACTIVE_SITE_FILE" | tr -d '[:space:]')
        if [[ -n "$site" ]]; then
            echo "$site"
            return 0
        fi
    fi

    # 2) Autodetección dentro del contenedor
    local detected
    detected=$(docker compose --project-name erpnext exec -T backend bash -c '
        ls /home/frappe/frappe-bench/sites/ 2>/dev/null \
        | grep -vE "^(apps\.json|apps\.txt|assets|common_site_config\.json|\.build|archived|apps\.txt)$" \
        | head -1
    ' 2>/dev/null | tr -d "\r" | tr -d "[:space:]")

    if [[ -n "$detected" ]]; then
        echo "$detected"
        return 0
    fi

    return 1
}

# ─── Registra el sitio activo ───
set_active_site() {
    local site="$1"
    if [[ -z "$site" ]]; then
        error "set_active_site: se requiere el nombre del sitio"
        return 1
    fi
    mkdir -p "$(dirname "$ACTIVE_SITE_FILE")"
    echo "$site" > "$ACTIVE_SITE_FILE"
    return 0
}

# ─── Falla con error si no hay sitio activo ───
require_active_site() {
    local site
    site=$(get_active_site)
    if [[ -z "$site" ]]; then
        error "No se detectó ningún sitio activo."
        error "💡 Crea un sitio con la opción [6] o revisa $ACTIVE_SITE_FILE"
        return 1
    fi
    echo "$site"
    return 0
}