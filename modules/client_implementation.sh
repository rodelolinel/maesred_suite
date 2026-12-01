#!/usr/bin/env bash
# =============================================================================
# MODULO: Implementacion guiada de clientes Lab 17025
# No modifica los modulos existentes de la suite.
# =============================================================================

IMPL_DIR="${PLATFORM_DIR}/implementaciones"
IMPL_STATE="${IMPL_DIR}/current.env"
IMPL_SITE=""
IMPL_CONFIG=""
mkdir -p "$IMPL_DIR"

impl_load_state() {
    if [[ -f "$IMPL_STATE" ]]; then
        # shellcheck disable=SC1090
        source "$IMPL_STATE"
    fi
}

impl_save_state() {
    {
        echo "IMPL_SITE='${IMPL_SITE}'"
        echo "IMPL_CONFIG='${IMPL_CONFIG}'"
    } > "$IMPL_STATE"
}

impl_backend_id() {
    docker compose --project-name erpnext ps -q backend 2>/dev/null || true
}

impl_require_backend() {
    local cid
    cid="$(impl_backend_id)"
    if [[ -z "$cid" ]]; then
        error "No hay backend de la suite en ejecucion."
        info "Use la opcion [3] Instalar o levante el stack primero."
        return 1
    fi
}

impl_require_site() {
    impl_load_state
    if [[ -z "${IMPL_SITE:-}" ]]; then
        error "Primero cree o seleccione un sitio en el paso 2."
        return 1
    fi
    if ! docker compose --project-name erpnext exec -T backend \
        test -d "/home/frappe/frappe-bench/sites/${IMPL_SITE}" 2>/dev/null; then
        error "El sitio '${IMPL_SITE}' no existe en el backend."
        return 1
    fi
}

impl_site_apps() {
    docker compose --project-name erpnext exec -T backend \
        bench --site "$IMPL_SITE" list-apps 2>/dev/null || true
}

impl_step_preflight() {
    section_header "1. Diagnostico previo"
    local ok=1
    if ! docker info >/dev/null 2>&1; then
        error "Docker no esta disponible."
        ok=0
    fi
    if ! docker compose --project-name erpnext ps 2>/dev/null | grep -q "Up"; then
        warning "El stack 'erpnext' no aparece arriba; el paso 2 fallara."
        ok=0
    fi
    if [[ ! -d "$BUILD_DIR/frappe_docker" ]]; then
        warning "No existe $BUILD_DIR/frappe_docker."
    fi
    if [[ "$ok" -eq 1 ]]; then
        success "Docker y stack disponibles."
    fi
    info "Directorio de implementaciones: $IMPL_DIR"
    read -rp "    Presiona ENTER para continuar..." _
}

impl_step_create_site() {
    section_header "2. Crear sitio del cliente"
    impl_require_backend || return 1

    local site_name admin_password db_password
    read -rp "    Nombre del sitio (ej. cliente.lab17025.local): " site_name
    if [[ -z "$site_name" ]]; then
        error "El nombre del sitio es obligatorio."
        return 1
    fi
    if docker compose --project-name erpnext exec -T backend \
        test -d "/home/frappe/frappe-bench/sites/${site_name}" 2>/dev/null; then
        error "El sitio '${site_name}' ya existe."
        return 1
    fi
    read -rsp "    Contrasena del administrador: " admin_password
    echo ""
    if [[ -f "$GITOPS_DIR/erpnext.env" ]]; then
        db_password="$(grep '^DB_PASSWORD=' "$GITOPS_DIR/erpnext.env" | cut -d '=' -f2- || true)"
    fi
    if [[ -z "${db_password:-}" ]]; then
        read -rsp "    Contrasena root de MariaDB: " db_password
        echo ""
    fi
    if ! confirm "Crear sitio '${site_name}' con Lab 17025?"; then
        warning "Creacion cancelada."
        return 0
    fi

    docker compose --project-name erpnext exec -T backend \
        bench new-site --mariadb-user-host-login-scope=% \
        --db-root-username root \
        --db-root-password "$db_password" \
        --db-host db \
        --admin-password "$admin_password" \
        --install-app lab17025 \
        "$site_name" || return 1

    docker compose --project-name erpnext exec -T backend \
        bench --site "$site_name" enable-scheduler || true

    IMPL_SITE="$site_name"
    impl_save_state
    if declare -F set_active_site >/dev/null 2>&1; then
        set_active_site "$site_name" || true
    fi
    success "Sitio '${site_name}' creado."
}

impl_step_install_app() {
    section_header "3. Instalar y migrar Lab 17025"
    impl_require_site || return 1
    local apps
    apps="$(impl_site_apps)"
    if ! grep -qx "lab17025" <<< "$apps"; then
        info "Instalando lab17025..."
        docker compose --project-name erpnext exec -T backend \
            bench --site "$IMPL_SITE" install-app lab17025 || return 1
    else
        success "lab17025 ya esta instalada."
    fi
    docker compose --project-name erpnext exec -T backend \
        bench --site "$IMPL_SITE" migrate || return 1
    docker compose --project-name erpnext exec -T backend \
        bench --site "$IMPL_SITE" clear-cache || true
    success "Aplicacion migrada y cache limpia."
}

impl_step_load_config() {
    section_header "4. Cargar configuracion y seed"
    impl_require_site || return 1
    local config_path config_host
    read -rp "    Ruta del JSON exportado por Lab 17025: " config_path
    if [[ ! -f "$config_path" ]]; then
        error "No existe el archivo: $config_path"
        return 1
    fi
    config_host="$config_path"
    IMPL_CONFIG="$config_host"
    impl_save_state

    local cid
    cid="$(impl_backend_id)"
    docker cp "$config_host" "${cid}:/tmp/lab17025_config.json" || return 1

    cat > /tmp/lab17025_import.py <<'PY'
from lab17025.scripts.provision_cliente import execute
import frappe
print(execute("/tmp/lab17025_config.json", dry_run=True))
PY
    docker cp /tmp/lab17025_import.py "${cid}:/tmp/lab17025_import.py"

    info "Validacion en seco..."
    docker compose --project-name erpnext exec -T backend bash -lc \
        "cd /home/frappe/frappe-bench && bench --site '${IMPL_SITE}' console < /tmp/lab17025_import.py" || return 1

    if confirm "Aplicar la configuracion en el sitio '${IMPL_SITE}'?"; then
        cat > /tmp/lab17025_import_live.py <<'PY'
from lab17025.scripts.provision_cliente import execute
print(execute("/tmp/lab17025_config.json", dry_run=False))
PY
        docker cp /tmp/lab17025_import_live.py "${cid}:/tmp/lab17025_import_live.py"
        docker compose --project-name erpnext exec -T backend bash -lc \
            "cd /home/frappe/frappe-bench && bench --site '${IMPL_SITE}' console < /tmp/lab17025_import_live.py" || return 1
        docker compose --project-name erpnext exec -T backend \
            bench --site "$IMPL_SITE" clear-cache || true
        success "Configuracion importada. Metodos, reglas y formatos quedan en Borrador."
    else
        warning "Importacion cancelada; no se modifico el sitio."
    fi
}

impl_step_review() {
    section_header "5. Revision y aprobacion"
    impl_require_site || return 1
    info "Revise en el sitio antes de operar:"
    echo "    - Metodos en Borrador y sus variables."
    echo "    - Reglas de decision en Borrador."
    echo "    - Formatos de informe en Borrador."
    echo "    - Roles, usuarios y permisos."
    echo "    - Equipos, calibraciones y QC."
    echo ""
    info "La suite no aprueba automaticamente ningun registro."
    read -rp "    Presiona ENTER cuando Calidad haya revisado..." _
}

impl_step_validate() {
    section_header "6. Validacion tecnica"
    impl_require_site || return 1
    docker compose --project-name erpnext exec -T backend \
        bench --site "$IMPL_SITE" list-apps || return 1
    docker compose --project-name erpnext exec -T backend \
        bench --site "$IMPL_SITE" clear-cache || true
    info "Si el sitio es de desarrollo, ejecute la suite de pruebas."
    info "En produccion, valide con el checklist de implementacion."
    read -rp "    Presiona ENTER para continuar..." _
}

impl_step_backup() {
    section_header "7. Backup de cierre"
    impl_require_site || return 1
    local cid ts latest dest
    cid="$(impl_backend_id)"
    docker compose --project-name erpnext exec -T backend \
        bench --site "$IMPL_SITE" backup --with-files || return 1
    ts="$(date +%Y%m%d_%H%M%S)"
    dest="${BACKUPS_DIR}/implementacion_${IMPL_SITE}_${ts}"
    mkdir -p "$dest"
    latest="$(docker compose --project-name erpnext exec -T backend bash -lc \
        "ls -t /home/frappe/frappe-bench/sites/${IMPL_SITE}/private/backups/*database.sql.gz | head -1" | tr -d '\r')"
    if [[ -n "$latest" ]]; then
        docker cp "${cid}:${latest}" "$dest/" || true
        docker compose --project-name erpnext exec -T backend bash -lc \
            "cd /home/frappe/frappe-bench/sites/${IMPL_SITE}/private/backups && ls -t *files.tar *private-files.tar 2>/dev/null | head -2" | while read -r f; do
                [[ -n "$f" ]] && docker cp "${cid}:/home/frappe/frappe-bench/sites/${IMPL_SITE}/private/backups/${f}" "$dest/" || true
            done
    fi
    success "Backup guardado en: $dest"
}

impl_step_status() {
    section_header "8. Estado de la implementacion"
    impl_load_state
    echo "    Sitio:   ${IMPL_SITE:-no definido}"
    echo "    Config:  ${IMPL_CONFIG:-no definida}"
    echo "    Estado:  $( [[ -f "$IMPL_STATE" ]] && echo 'en progreso' || echo 'sin iniciar' )"
    echo "    Archivo: $IMPL_STATE"
    read -rp "    Presiona ENTER para continuar..." _
}

show_impl_menu() {
    clear
    colorize "cyan" "    ============================================================"
    colorize "cyan" "          IMPLEMENTACION DE CLIENTES - LAB 17025"
    colorize "cyan" "    ============================================================"
    impl_load_state
    echo "    Sitio actual: ${IMPL_SITE:-no definido}"
    echo "    Config:       ${IMPL_CONFIG:-no definida}"
    echo ""
    echo "    [1] Diagnostico previo"
    echo "    [2] Crear sitio del cliente"
    echo "    [3] Instalar y migrar Lab 17025"
    echo "    [4] Cargar configuracion y seed"
    echo "    [5] Revision y aprobacion"
    echo "    [6] Validacion tecnica"
    echo "    [7] Backup de cierre"
    echo "    [8] Ver estado"
    echo "    [0] Volver al menu principal"
    echo ""
}

module_client_implementation() {
    while true; do
        show_impl_menu
        read -rp "    Opcion: " opt
        case "$opt" in
            1) impl_step_preflight ;;
            2) impl_step_create_site ;;
            3) impl_step_install_app ;;
            4) impl_step_load_config ;;
            5) impl_step_review ;;
            6) impl_step_validate ;;
            7) impl_step_backup ;;
            8) impl_step_status ;;
            0|q|Q) return 0 ;;
            *) error "Opcion invalida."; sleep 1 ;;
        esac
        echo ""
        read -rp "    Presiona ENTER para volver al menu..." _
    done
}
