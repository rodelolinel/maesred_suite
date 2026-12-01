#!/usr/bin/env bash
# =============================================================================
# Frappe ERPNext Operations Manager
# =============================================================================
set -euo pipefail
readonly SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
readonly LIB_DIR="${SCRIPT_DIR}/lib"
readonly MODULES_DIR="${SCRIPT_DIR}/modules"

# ─── Directorio base de trabajo de la plataforma ───
# Todo lo que genere la suite (builds, gitops, backups, sites, apps)
# vivirá aquí y NO en $HOME.
export PLATFORM_DIR="${PLATFORM_DIR:-/home/maesred/plataforma/frappe}"
export GITOPS_DIR="${PLATFORM_DIR}/gitops"
export BUILD_DIR="${PLATFORM_DIR}/build"
export BACKUPS_DIR="${PLATFORM_DIR}/backups"
export APPS_DIR="${PLATFORM_DIR}/apps"
export SITES_DIR="${PLATFORM_DIR}/sites"
export LOGS_DIR="${PLATFORM_DIR}/logs"

# Crear la estructura base si no existe
mkdir -p "$GITOPS_DIR" "$BUILD_DIR" "$BACKUPS_DIR" "$APPS_DIR" "$SITES_DIR" "$LOGS_DIR"

# ─── Cargar librerías ───
source "${LIB_DIR}/colors.sh"
source "${LIB_DIR}/utils.sh"
source "${LIB_DIR}/docker.sh"
source "${MODULES_DIR}/build.sh"
source "${MODULES_DIR}/publish.sh"
source "${MODULES_DIR}/install.sh"
source "${MODULES_DIR}/backup.sh"
source "${MODULES_DIR}/restore.sh"
source "${MODULES_DIR}/create_site.sh"   # <-- NUEVO
source "${MODULES_DIR}/delete_site.sh"   # <-- NUEVO
source "${MODULES_DIR}/create_app.sh"   # <-- NUEVO
source "${MODULES_DIR}/delete_app.sh"   # <-- NUEVO
source "${MODULES_DIR}/check_assets.sh"
source "${MODULES_DIR}/dev_menu.sh"
source "${MODULES_DIR}/client_implementation.sh"

# ─── Banner ───
show_banner() {
    clear
    echo ""
    colorize "cyan" "    ╔══════════════════════════════════════════════════════════════╗"
    colorize "cyan" "    ║                                                              ║"
    colorize "cyan" "    ║           🏗️  FRAPPE ERPNext - Operations Manager            ║"
    colorize "cyan" "    ║                                                              ║"
    colorize "cyan" "    ╚══════════════════════════════════════════════════════════════╝"
    echo ""
}

# ─── Menú ───
show_menu() {
    colorize "yellow" "    ┌─────────────────────────────────────────────────────────────┐"
    echo    "    │  Selecciona una operación:                                  │"
    colorize "yellow" "    ├─────────────────────────────────────────────────────────────┤"
    echo    "    │                                                             │"
    colorize "green"  "    │   [1] 🐳  Crear imagen Docker (Build)                       │"
    colorize "green"  "    │   [2] 📤  Publicar en Docker Hub (Push)                     │"
    echo    "    │                                                             │"
    colorize "green"  "    │   [3] ⬇️   Descargar e instalar                             │"
    colorize "green"  "    │   [4] 💾  Crear backup                                      │"
    colorize "green"  "    │   [5] 🔄  Restaurar desde backup                            │"
    echo    "    │                                                             │"
    colorize "cyan"   "    │   [6] ➕  Crear nuevo sitio (Multi-tenant)                  │"
    colorize "red"    "    │   [7] 🗑️  Eliminar sitio existente (Drop Site)              │"
    colorize "yellow" "    │   [8] 🛠️  Crear nueva App Frappe (Dev)                      │" # <-- NUEVO
    colorize "red"    "    │   [9] 🗑️  Eliminar App Frappe                               │" # <-- NUEVO
    colorize "green"  "    │   [10] 🗑️  Diagnosticar Assets                              │"
    colorize "cyan"   "    │   [11] 🛠️  Menú de Desarrollo (Dev)                         │"
    colorize "cyan"   "    │   [12] 🧪  Implementación de clientes Lab 17025            │"
    echo    "    │                                                             │"
    colorize "yellow" "    ├─────────────────────────────────────────────────────────────┤"
    colorize "red"    "    │   [0] ❌  Salir                                             │"
    colorize "yellow" "    └─────────────────────────────────────────────────────────────┘"
    echo ""
}

# ─── Bucle principal ───
main() {
    check_dependency "docker"
    check_dependency "git"
    while true; do
        show_banner
        show_menu
        read -rp "    👉  Tu elección: " choice
        echo ""
        case "${choice}" in
            1) module_build ;;
            2) module_publish ;;
            3) module_install ;;
            4) module_backup ;;
            5) module_restore ;;
            6) module_create_site ;;  # <-- NUEVO
            7) module_delete_site ;;  # <-- NUEVO
            8) module_create_app ;;   # <-- NUEVO
            9) module_delete_app ;;   # <-- NUEVO
            10) module_check_assets ;;
            11) dev_menu ;;
            12) module_client_implementation ;;
            
            0|q|Q|exit)
                colorize "green" "    👋 ¡Hasta luego!"
                exit 0
                ;;
            *)
                error "Opción inválida. Intenta de nuevo."
                sleep 1
                ;;
        esac
    done
}

main "$@"
