#!/usr/bin/env bash
# =============================================================================
# MÓDULO: Crear Nuevo Sitio en ERPNext Existente
# =============================================================================
module_create_site() {
    section_header "🏗️  CREAR NUEVO SITIO"
    local SITE_NAME=""
    local DB_PASSWORD=""
    local ADMIN_PASSWORD=""

    # ─── Leer configuración existente ───
    if [[ -f "$GITOPS_DIR/erpnext.env" ]]; then
        DB_PASSWORD=$(grep "^DB_PASSWORD=" "$GITOPS_DIR/erpnext.env" | cut -d '=' -f2)
        ADMIN_PASSWORD=$(grep "^ADMIN_PASSWORD=" "$GITOPS_DIR/erpnext.env" | cut -d '=' -f2)
    fi

    # ─── Verificar que los contenedores estén corriendo ───
    if ! docker compose --project-name erpnext ps | grep -q "Up"; then
        error "Los contenedores de ERPNext no están corriendo."
        info "Inicia la instalación primero (opción [3] del menú)."
        return 1
    fi

    # ─── Inputs ───
    read -rp "    🌐 Nombre del nuevo sitio (ej. demo.tudominio.com): " SITE_NAME
    if [[ -z "$SITE_NAME" ]]; then
        error "El nombre del sitio es obligatorio."
        return 1
    fi

    # ─── Verificar si ya existe ───
    local site_exists
    site_exists=$(docker compose --project-name erpnext exec -T backend bash -c "ls -d /home/frappe/frappe-bench/sites/$SITE_NAME 2>/dev/null" || echo "")
    if [[ -n "$site_exists" ]]; then
        error "El sitio '$SITE_NAME' ya existe en el servidor."
        return 1
    fi

    # ─── Selección de apps ───
    echo ""
    colorize "yellow" "    Selecciona las apps a instalar en este sitio:"
    echo "    (La imagen ya las contiene, aquí eliges cuáles activar)"
    echo ""
    read -rp "    📦 ¿Instalar ERPNext? [Y/n]: " INSTALL_ERPNEXT
    read -rp "    📦 ¿Activar Frappe CRM? [y/N]: " INSTALL_CRM
    read -rp "    👥 ¿Activar Frappe HRMS? [y/N]: " INSTALL_HRMS
    read -rp "    📦 ¿Activar Frappe BLOG? [y/N]: " INSTALL_BLOG
    read -rp "    🖨️  ¿Activar Print Designer? [y/N]: " INSTALL_PRINT_DESIGNER
    read -rp "    🎨 ¿Activar Frappe Builder? [y/N]: " INSTALL_BUILDER

    INSTALL_ERPNEXT=$(echo "${INSTALL_ERPNEXT:-y}" | tr '[:upper:]' '[:lower:]')
    INSTALL_CRM=$(echo "$INSTALL_CRM" | tr '[:upper:]' '[:lower:]')
    INSTALL_HRMS=$(echo "$INSTALL_HRMS" | tr '[:upper:]' '[:lower:]')
    INSTALL_BLOG=$(echo "$INSTALL_BLOG" | tr '[:upper:]' '[:lower:]')
    INSTALL_PRINT_DESIGNER=$(echo "$INSTALL_PRINT_DESIGNER" | tr '[:upper:]' '[:lower:]')
    INSTALL_BUILDER=$(echo "$INSTALL_BUILDER" | tr '[:upper:]' '[:lower:]')

    local INSTALL_FLAGS=""
    [[ "$INSTALL_ERPNEXT" == "y" ]]        && INSTALL_FLAGS="$INSTALL_FLAGS --install-app erpnext"
    [[ "$INSTALL_CRM" == "y" ]]            && INSTALL_FLAGS="$INSTALL_FLAGS --install-app crm"
    [[ "$INSTALL_HRMS" == "y" ]]           && INSTALL_FLAGS="$INSTALL_FLAGS --install-app hrms"
    [[ "$INSTALL_BLOG" == "y" ]]           && INSTALL_FLAGS="$INSTALL_FLAGS --install-app blog"
    [[ "$INSTALL_PRINT_DESIGNER" == "y" ]] && INSTALL_FLAGS="$INSTALL_FLAGS --install-app print_designer"
    [[ "$INSTALL_BUILDER" == "y" ]]        && INSTALL_FLAGS="$INSTALL_FLAGS --install-app builder"

    echo ""
    info "Sitio:           ${SITE_NAME}"
    info "Apps a instalar: ${INSTALL_FLAGS}"
    echo ""

    if ! confirm "¿Confirmas la creación del sitio '${SITE_NAME}'?"; then
        warning "Creación cancelada por el usuario."
        return 0
    fi

    # ─── Crear sitio ───
    section_header "🏗️  CREANDO SITIO"
    info "Creando sitio: ${SITE_NAME}"
    info "Esto puede tardar varios minutos..."
    echo ""

    docker compose --project-name erpnext exec backend \
        bench new-site --mariadb-user-host-login-scope=% \
        --db-root-username root \
        --db-root-password "$DB_PASSWORD" \
        --db-host db \
        $INSTALL_FLAGS \
        --admin-password "${ADMIN_PASSWORD:-admin}" \
        "$SITE_NAME"

    if [[ $? -eq 0 ]]; then
        success "Sitio '${SITE_NAME}' creado exitosamente."

        info "Habilitando planificador (scheduler)..."
        docker compose --project-name erpnext exec backend \
            bench --site "$SITE_NAME" enable-scheduler

        # ⭐ NUEVO: registrar como sitio activo
        if set_active_site "$SITE_NAME"; then
            success "Sitio activo registrado en: $ACTIVE_SITE_FILE"
        else
            warning "No se pudo registrar el sitio activo, pero el sitio se creó correctamente."
        fi

        section_header "🎉 ¡SITIO CREADO!"
        info "📍  Acceso:     http://${SITE_NAME}:8080"
        info "👤  Usuario:    Administrator"
        info "🔑  Contraseña: ${ADMIN_PASSWORD:-admin}"
        info "🎯  Sitio activo actual: ${SITE_NAME}"
    else
        error "Error al crear el sitio '${SITE_NAME}'."
        return 1
    fi
    echo ""
    read -rp "    Presiona ENTER para volver al menú principal..."
}