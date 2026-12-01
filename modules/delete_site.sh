#!/usr/bin/env bash
# =============================================================================
# MÓDULO: Eliminar Sitio en ERPNext Existente (Drop Site)
# =============================================================================
module_delete_site() {
    section_header "🗑️  ELIMINAR SITIO (DROP SITE)"

    # ─── Rutas ───
    local PLATFORM_DIR="${PLATFORM_DIR:-/home/maesred/plataforma/frappe}"
    local GITOPS_DIR="${GITOPS_DIR:-${PLATFORM_DIR}/gitops}"

    # ─── Verificar que los contenedores estén corriendo ───
    if ! docker compose --project-name erpnext ps | grep -q "Up"; then
        error "Los contenedores de ERPNext no están corriendo."
        return 1
    fi

    # ─── Detectar sitio activo ───
    local active_site
    active_site=$(get_active_site 2>/dev/null || echo "")

    # ─── Listar sitios existentes ───
    info "Obteniendo lista de sitios existentes..."
    local sites_list

    sites_list=$(docker compose --project-name erpnext exec -T backend bash -c "find /home/frappe/frappe-bench/sites/ -mindepth 1 -maxdepth 1 -type d -exec basename {} \; | grep -v '^assets$'" | tr -d '\r')

    if [[ -z "$sites_list" ]]; then
        warning "No se encontraron sitios en el servidor."
        return 1
    fi

    echo ""
    colorize "yellow" "    Sitios disponibles:"
    echo ""
    # Marcar el activo
    local i=1
    local site_array=()
    while IFS= read -r site; do
        [[ -z "$site" ]] && continue
        if [[ "$site" == "$active_site" ]]; then
            printf "       [%d] %s  ⭐ (activo)\n" "$i" "$site"
        else
            printf "       [%d] %s\n" "$i" "$site"
        fi
        site_array+=("$site")
        ((i++))
    done <<< "$sites_list"
    echo ""

    local total="${#site_array[@]}"
    read -rp "    👉 Selecciona el número del sitio a ELIMINAR: " choice

    if ! [[ "$choice" =~ ^[0-9]+$ ]] || [[ "$choice" -lt 1 ]] || [[ "$choice" -gt "$total" ]]; then
        error "Selección inválida"
        return 1
    fi

    local selected_site="${site_array[$((choice-1))]}"

    echo ""
    warning "⚠️  ADVERTENCIA CRÍTICA ⚠️"
    warning "Esta acción eliminará PERMANENTEMENTE la base de datos y todos los archivos del sitio:"
    colorize "red" "       ➤ ${selected_site}"
    echo ""
    info "Esta acción NO se puede deshacer a menos que tengas un backup reciente (Opción 4)."
    echo ""

    if ! confirm "¿Estás SEGURO de que deseas eliminar '${selected_site}'?"; then
        warning "Eliminación cancelada por el usuario."
        return 0
    fi

    read -rp "    🔴 Escribe el nombre exacto del sitio ('${selected_site}') para confirmar: " confirm_name
    if [[ "$confirm_name" != "$selected_site" ]]; then
        error "El nombre no coincide. Eliminación cancelada por seguridad."
        return 1
    fi

    # ─── Eliminar sitio ───
    section_header "🗑️  ELIMINANDO SITIO"
    info "Ejecutando 'bench drop-site' en ${selected_site}..."

    docker compose --project-name erpnext exec backend \
        bench drop-site "$selected_site" --force

    if [[ $? -eq 0 ]]; then
        success "Sitio '${selected_site}' eliminado exitosamente."

        # ⭐ Si era el sitio activo, actualizar active_site.txt
        if [[ "$selected_site" == "$active_site" ]]; then
            info "El sitio eliminado era el activo. Actualizando registro..."
            # Buscar el siguiente sitio disponible
            local remaining_sites
            remaining_sites=$(docker compose --project-name erpnext exec -T backend bash -c "find /home/frappe/frappe-bench/sites/ -mindepth 1 -maxdepth 1 -type d -exec basename {} \; | grep -v '^assets$' | grep -v '^$selected_site$'" | tr -d '\r' | head -1)

            if [[ -n "$remaining_sites" ]]; then
                set_active_site "$remaining_sites"
                success "Nuevo sitio activo: $remaining_sites"
            else
                rm -f "$ACTIVE_SITE_FILE" 2>/dev/null || true
                warning "No quedan sitios. Eliminado active_site.txt"
            fi
        fi

        section_header "✅ ELIMINACIÓN COMPLETADA"
        info "El sitio '${selected_site}' y su base de datos han sido eliminados del servidor."
        info "Los archivos fueron movidos a la carpeta 'archived/sites' por seguridad."
        info "Recuerda eliminar manualmente el registro DNS y la configuración en tu Proxy Inverso (Cloudflare) si aplica."
    else
        error "Error al eliminar el sitio '${selected_site}'."
        return 1
    fi
    echo ""
    read -rp "    Presiona ENTER para volver al menú principal..."
}