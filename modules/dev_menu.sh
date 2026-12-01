#!/usr/bin/env bash
# =============================================================================
# MÓDULO: Menú de Desarrollo - Comandos comunes durante el desarrollo
# =============================================================================
# Este módulo agrupa los comandos más frecuentes para evitar recordarlos
# y para reducir el riesgo de errores al escribirlos manualmente.
# =============================================================================

# GITOPS_DIR y COMPOSE_FILE se declaran en lib/utils.sh
# NO redeclarar aquí

# ─── Helper: ejecutar docker compose con el yaml generado ───
_dc() {
    docker compose --project-name erpnext -f "$COMPOSE_FILE" "$@"
}

# ─── D1: Build TODAS las apps ───
_dev_build_all() {
    section_header "🔨 BUILD - TODAS LAS APPS"
    warning "Esto puede tardar varios minutos..."
    if ! confirm "¿Continuar"; then return 0; fi
    
    _dc exec backend bench build
    success "✅ Build completado"
    echo ""
    info "💡 Ahora ejecuta [DB] para recrear symlinks"
    read -rp "    Presiona ENTER para continuar..."
}

# ─── D2: Build UNA app específica ───
_dev_build_one() {
    section_header "🔨 BUILD - UNA APP"
    
    # Listar apps disponibles
    local apps
    apps=$(_dc exec -T backend ls /home/frappe/frappe-bench/apps/ 2>/dev/null | tr '\n' ' ')
    info "Apps disponibles: $apps"
    echo ""
    
    read -rp "    📦 Nombre de la app (ej: maesred_energy): " APP_NAME
    if [[ -z "$APP_NAME" ]]; then
        warning "No especificaste una app."
        return 0
    fi
    
    if ! confirm "¿Build de '$APP_NAME'"; then return 0; fi
    
    _dc exec backend bench build --app "$APP_NAME"
    success "✅ Build de $APP_NAME completado"
    echo ""
    info "💡 Ahora ejecuta [DB] para recrear symlinks"
    read -rp "    Presiona ENTER para continuar..."
}

# ─── D3: After-Edit (el más usado) ───
_dev_after_edit() {
    set +e
    set +u
    set +o pipefail

    section_header "🚀 AFTER-EDIT"

    # ─── Detectar sitio activo ───
    local SITE_NAME
    SITE_NAME=$(get_active_site)
    if [[ -z "$SITE_NAME" ]]; then
        error "No se detectó ningún sitio activo."
        error "💡 Crea un sitio con la opción [6] o revisa $ACTIVE_SITE_FILE"
        read -rp "    Presiona ENTER para continuar..."
        set -e; set -u; set -o pipefail
        return 1
    fi
    info "🎯 Sitio activo: ${SITE_NAME}"
    echo ""
    info "Ejecutando: build + symlinks + cache + restart"
    echo ""

    if ! confirm "¿Continuar con el ciclo completo"; then
        set -e; set -u; set -o pipefail
        return 0
    fi

    echo ""
    info "1/5 → Build..."
    _dc exec backend bench build

    echo ""
    info "2/5 → Crear symlinks..."
    _dev_recreate_symlinks_silent

    echo ""
    info "3/5 → Limpiar caché..."
    _dc exec backend bench --site "$SITE_NAME" clear-cache
    _dc exec backend bench --site "$SITE_NAME" clear-website-cache
    _dc exec redis-cache redis-cli FLUSHALL >/dev/null 2>&1 || true

    echo ""
    info "4/5 → Reiniciar backend y frontend..."
    _dc restart backend frontend

    echo ""
    sleep 5
    info "5/5 → Verificando..."
    local status
    status=$(curl -s -o /dev/null -w "%{http_code}" \
        -H "Host: ${SITE_NAME}" \
        "http://localhost:8080/login" 2>/dev/null || echo "000")

    if [[ "$status" == "200" ]]; then
        success "✅ Login OK ($status)"
    else
        warning "⚠️  Login responde HTTP $status (sitio: $SITE_NAME)"
    fi

    echo ""
    success "🎉 Ciclo After-Edit completado"
    read -rp "    Presiona ENTER para continuar..."

    set -e; set -u; set -o pipefail
}

# ─── D4: Limpiar caché ───
_dev_clear_cache() {
    section_header "🧹 LIMPIAR CACHÉ"

    local SITE_NAME
    SITE_NAME=$(get_active_site)
    if [[ -z "$SITE_NAME" ]]; then
        error "No se detectó ningún sitio activo."
        read -rp "    Presiona ENTER para continuar..."
        return 1
    fi
    info "🎯 Sitio activo: ${SITE_NAME}"
    echo ""

    if ! confirm "¿Limpiar caché del sitio + Redis"; then return 0; fi

    _dc exec backend bench --site "$SITE_NAME" clear-cache
    _dc exec backend bench --site "$SITE_NAME" clear-website-cache
    _dc exec redis-cache redis-cli FLUSHALL >/dev/null 2>&1 || true
    _dc exec redis-queue redis-cli FLUSHALL >/dev/null 2>&1 || true

    success "✅ Caché limpiada"
    read -rp "    Presiona ENTER para continuar..."
}


# ─── D5: Reiniciar backend ───
_dev_restart_backend() {
    section_header "♻️  REINICIAR BACKEND"
    _dc restart backend
    sleep 5
    success "✅ Backend reiniciado"
    read -rp "    Presiona ENTER para continuar..."
}

# ─── D6: Reiniciar frontend ───
_dev_restart_frontend() {
    section_header "♻️  REINICIAR FRONTEND"
    _dc restart frontend
    sleep 5
    success "✅ Frontend reiniciado"
    read -rp "    Presiona ENTER para continuar..."
}

# ─── D7: Reiniciar todo ───
_dev_restart_all() {
    section_header "🔄 REINICIAR TODO"
    warning "Se reiniciarán backend, frontend, websocket, queues y scheduler."
    if ! confirm "¿Continuar"; then return 0; fi
    
    _dc restart backend frontend websocket queue-short queue-long scheduler
    sleep 10
    success "✅ Todos los servicios reiniciados"
    read -rp "    Presiona ENTER para continuar..."
}

# ─── D8: Ver estado de assets ───
_dev_status_assets() {
    section_header "📊 ESTADO DE ASSETS"

    local SITE_NAME
    SITE_NAME=$(get_active_site)
    if [[ -z "$SITE_NAME" ]]; then
        error "No se detectó ningún sitio activo."
        read -rp "    Presiona ENTER para continuar..."
        return 1
    fi
    info "🎯 Sitio activo: ${SITE_NAME}"
    echo ""

    local backend_assets frontend_assets http_status
    backend_assets=$(_dc exec -T backend ls /home/frappe/frappe-bench/assets/ 2>/dev/null | wc -l)
    frontend_assets=$(_dc exec -T frontend ls /home/frappe/frappe-bench/assets/ 2>/dev/null | wc -l)
    http_status=$(curl -s -o /dev/null -w "%{http_code}" \
        -H "Host: ${SITE_NAME}" \
        "http://localhost:8080/login" 2>/dev/null || echo "000")

    echo ""
    info "Backend ve:    $backend_assets carpetas en assets/"
    info "Frontend ve:   $frontend_assets carpetas en assets/"
    info "HTTP /login:   $http_status (Host: ${SITE_NAME})"
    echo ""

    if [[ "$backend_assets" == "$frontend_assets" && "$http_status" == "200" ]]; then
        success "✅ Assets sincronizados correctamente"
    else
        warning "⚠️  Hay diferencias. Revisa los volúmenes."
    fi

    echo ""
    info "📦 Apps compiladas en assets/:"
    _dc exec -T backend ls /home/frappe/frappe-bench/assets/ 2>/dev/null | sed 's/^/    - /'

    echo ""
    read -rp "    Presiona ENTER para continuar..."
}

# ─── D9: Ver logs en vivo ───
_dev_logs_live() {
    section_header "🔍 LOGS EN VIVO"
    info "Ctrl+C para salir"
    echo ""
    sleep 2
    _dc logs -f --tail=50 backend frontend
}

# ─── DA: Ver permisos del rol ───
_dev_permissions() {
    section_header "📋 PERMISOS DEL ROL 'Cliente Maesred'"

    # Obtener password de la BD desde el .env
    local db_pass
    db_pass=$(grep "^DB_PASSWORD=" "$GITOPS_DIR/erpnext.env" 2>/dev/null | cut -d= -f2)

    if [[ -z "$db_pass" ]]; then
        error "No se encontró DB_PASSWORD en $GITOPS_DIR/erpnext.env"
        read -rp "    Presiona ENTER para continuar..."
        return 1
    fi

    echo ""
    colorize "cyan" "    Permisos por DocType:"
    echo ""

    _dc exec -T db mariadb -u root -p"$db_pass" -e "
    SELECT
        parent AS DocType,
        \`read\`   AS R,
        \`write\`  AS W,
        \`create\` AS C,
        \`delete\` AS D,
        \`report\` AS Rep,
        \`export\` AS Exp
    FROM \`tabDocPerm\`
    WHERE role = 'Cliente Maesred'
    ORDER BY parent, idx;
    " 2>/dev/null

    echo ""
    colorize "cyan" "    Rol Cliente Maesred:"
    echo ""

    _dc exec -T db mariadb -u root -p"$db_pass" -e "
    SELECT
        name       AS Rol,
        home_page  AS HomePage,
        desk_access AS Desk,
        disabled   AS Disabled
    FROM \`tabRole\`
    WHERE name = 'Cliente Maesred';
    " 2>/dev/null

    echo ""
    read -rp "    Presiona ENTER para continuar..."
}

# ─── DB: Recrear symlinks (función interna, también reutilizable) ───
_dev_recreate_symlinks_silent() {
    _dc exec -T frontend bash -c '
    cd /home/frappe/frappe-bench/assets/ 2>/dev/null || exit 0
    count=0
    for app in */; do
        [ -d "$app" ] || continue
        for subdir in dist/js dist/css js css; do
            target="$app$subdir"
            [ -d "$target" ] || continue
            cd "/home/frappe/frappe-bench/assets/$target" 2>/dev/null || continue
            for f in *.bundle.*.js *.bundle.*.css; do
                [ -e "$f" ] || continue
                ext="${f##*.}"
                base=$(echo "$f" | sed -E "s/\.([A-Z0-9]+)\.$ext\$/.$ext/")
                if [ "$base" != "$f" ] && [ ! -e "$base" ]; then
                    ln -s "$f" "$base"
                    count=$((count+1))
                fi
            done
            cd /home/frappe/frappe-bench/assets/
        done
    done
    echo "Symlinks creados: $count"
    ' 2>&1 | tail -1
}

# ─── DC: Backup rápido ───
_dev_backup_quick() {
    section_header "💾 BACKUP RÁPIDO"

    local SITE_NAME
    SITE_NAME=$(get_active_site)
    if [[ -z "$SITE_NAME" ]]; then
        error "No se detectó ningún sitio activo."
        read -rp "    Presiona ENTER para continuar..."
        return 1
    fi
    info "🎯 Sitio activo: ${SITE_NAME}"
    echo ""

    read -rp "    📝 Nombre del backup (ej: dev-$(date +%Y%m%d-%H%M)): " BACKUP_NAME
    BACKUP_NAME="${BACKUP_NAME:-dev-$(date +%Y%m%d-%H%M)}"

    if ! confirm "¿Crear backup '$BACKUP_NAME' de '${SITE_NAME}'"; then return 0; fi

    local dest="$BACKUPS_DIR/dev/$BACKUP_NAME"
    mkdir -p "$dest"

    info "Creando backup en el contenedor..."
    _dc exec backend bench --site "$SITE_NAME" backup --with-files

    info "Copiando al host..."
    docker cp "erpnext-backend-1:/home/frappe/frappe-bench/sites/${SITE_NAME}/private/backups/." \
        "$dest/" 2>/dev/null || true

    success "✅ Backup en: $dest"
    read -rp "    Presiona ENTER para continuar..."
}

# ─── DD: Shell en el backend ───
_dev_shell_backend() {
    section_header "📂 SHELL EN EL BACKEND"
    info "Abriendo shell interactivo en erpnext-backend-1..."
    info "Escribe 'exit' para salir."
    sleep 2
    docker exec -it erpnext-backend-1 bash
}

# ─── DE: bench console ───
_dev_bench_console() {
    section_header "🐍 BENCH CONSOLE"

    local SITE_NAME
    SITE_NAME=$(get_active_site)
    if [[ -z "$SITE_NAME" ]]; then
        error "No se detectó ningún sitio activo."
        read -rp "    Presiona ENTER para continuar..."
        return 1
    fi

    info "Abriendo bench console para ${SITE_NAME}..."
    info "Escribe 'exit()' para salir."
    sleep 2
    _dc exec backend bench --site "$SITE_NAME" console
}

# ─── DF: Ver último manifiesto ───
_dev_view_manifest() {
    section_header "📋 ÚLTIMO MANIFIESTO DE BACKUP"

    local backup_base="${BACKUP_BASE_DIR:-$HOME/erpnext_backups}"
    local latest
    latest=$(ls -t "$backup_base/" 2>/dev/null | head -1)

    if [[ -z "$latest" ]]; then
        error "No hay backups en $backup_base"
        read -rp "    Presiona ENTER para continuar..."
        return 1
    fi

    local manifest="$backup_base/$latest/MANIFEST.txt"
    if [[ ! -f "$manifest" ]]; then
        error "No existe MANIFEST.txt en el último backup"
        info "Backup: $latest"
        read -rp "    Presiona ENTER para continuar..."
        return 1
    fi

    echo ""
    colorize "cyan" "    Backup: $latest"
    echo ""
    cat "$manifest"

    echo ""
    read -rp "    Presiona ENTER para continuar..."
}

# ─── Menú principal de desarrollo ───
show_dev_menu() {
    clear
    echo ""
    colorize "cyan" "    ╔══════════════════════════════════════════════════════════════╗"
    colorize "cyan" "    ║           🛠️   MENÚ DE DESARROLLO - Frappe Dev                ║"
    colorize "cyan" "    ╚══════════════════════════════════════════════════════════════╝"
    echo ""
    colorize "yellow" "    ┌─────────────────────────────────────────────────────────────┐"
    colorize "yellow" "    │  COMPILAR Y APLICAR                                          │"
    colorize "yellow" "    ├─────────────────────────────────────────────────────────────┤"
    echo           "    │  [D1] 🔨  Build TODAS las apps                              │"
    echo           "    │  [D2] 🔨  Build UNA app específica                          │"
    colorize "green" "    │  [D3] 🚀  After-Edit (build + symlinks + cache + restart)   │"
    echo           "    │                                                             │"
    colorize "yellow" "    ├─────────────────────────────────────────────────────────────┤"
    colorize "yellow" "    │  LIMPIAR Y REINICIAR                                         │"
    colorize "yellow" "    ├─────────────────────────────────────────────────────────────┤"
    echo           "    │  [D4] 🧹  Limpiar caché (bench + Redis)                     │"
    echo           "    │  [D5] ♻️   Reiniciar backend                                 │"
    echo           "    │  [D6] ♻️   Reiniciar frontend                                │"
    echo           "    │  [D7] 🔄  Reiniciar TODO                                    │"
    echo           "    │                                                             │"
    colorize "yellow" "    ├─────────────────────────────────────────────────────────────┤"
    colorize "yellow" "    │  DIAGNÓSTICO                                                 │"
    colorize "yellow" "    ├─────────────────────────────────────────────────────────────┤"
    echo           "    │  [D8] 📊  Ver estado de assets                              │"
    echo           "    │  [D9] 🔍  Ver logs en vivo                                  │"
    echo           "    │  [DA] 📋  Ver permisos del rol Cliente Maesred              │"
    echo           "    │  [DB] 🔗  Recrear symlinks                                  │"
    echo           "    │                                                             │"
    colorize "yellow" "    ├─────────────────────────────────────────────────────────────┤"
    colorize "yellow" "    │  UTILIDADES                                                  │"
    colorize "yellow" "    ├─────────────────────────────────────────────────────────────┤"
    echo           "    │  [DC] 💾  Backup rápido del sitio                           │"
    echo           "    │  [DD] 📂  Shell en el backend                               │"
    echo           "    │  [DE] 🐍  bench console                                     │"
    echo           "    │  [DF] 📋  Ver último manifiesto de backup                    │"
    echo           "    │                                                             │"
    colorize "red"    "    ├─────────────────────────────────────────────────────────────┤"
    colorize "red"    "    │  [0]  ⬅️   Volver al menú principal                          │"
    colorize "red"    "    └─────────────────────────────────────────────────────────────┘"
    echo ""
}

# ─── Bucle del menú de desarrollo ───
dev_menu() {
    # Cargar DB_PASSWORD si no está
    if [[ -z "${DB_PASSWORD:-}" ]] && [[ -f "$GITOPS_DIR/erpnext.env" ]]; then
        DB_PASSWORD=$(grep "^DB_PASSWORD=" "$GITOPS_DIR/erpnext.env" | cut -d= -f2)
    fi
    
    while true; do
        show_dev_menu
        read -rp "    👉  Tu elección: " dev_choice
        echo ""
        case "${dev_choice}" in
            D1|d1) _dev_build_all ;;
            D2|d2) _dev_build_one ;;
            D3|d3) _dev_after_edit ;;
            D4|d4) _dev_clear_cache ;;
            D5|d5) _dev_restart_backend ;;
            D6|d6) _dev_restart_frontend ;;
            D7|d7) _dev_restart_all ;;
            D8|d8) _dev_status_assets ;;
            D9|d9) _dev_logs_live ;;
            DA|da) _dev_permissions ;;
            DB|db)
                section_header "🔗 RECREAR SYMLINKS"
                _dev_recreate_symlinks_silent
                success "✅ Symlinks recreados"
                read -rp "    Presiona ENTER para continuar..."
                ;;
            DC|dc) _dev_backup_quick ;;
            DD|dd) _dev_shell_backend ;;
            DE|de) _dev_bench_console ;;
            DF|df) _dev_view_manifest ;;
            0|q|Q)
                return 0
                ;;
            *)
                error "Opción inválida. Intenta de nuevo."
                sleep 1
                ;;
        esac
    done

    success "🎉 Ciclo After-Edit completado"
    
    set -e
    set -u
    set -o pipefail
    
    read -rp "    Presiona ENTER para continuar..."
}