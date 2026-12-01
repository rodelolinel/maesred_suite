#!/usr/bin/env bash
# =============================================================================
# MÓDULO: Backup de Maesred Energy / ERPNext 16 Suite
# Versión corregida (referencia) de `backup.sh` del repo de plataforma.
#
# Cambios frente al original:
#   1. SIN contraseñas en el MANIFEST ni en el `.env` copiado (redactado).
#   2. Retención que NO borra las carpetas de perfiles del instalador.
#   3. Estructura por perfil: backups/<perfil>/<timestamp>/ + hardlinks planos
#      (`*-database.sql.gz`, `*-files.tar`, `*-private-files.tar`) para que el
#      instalador los detecte.
#   4. Verificación gzip + chequeo de disco; MANIFEST al final (checksums completos).
# =============================================================================
module_backup() {
    set +e; set +u; set +o pipefail
    section_header "💾 CREACIÓN DE BACKUP"
    local PLATFORM_DIR="${PLATFORM_DIR:-/home/maesred/plataforma/frappe}"
    local GITOPS_DIR="${GITOPS_DIR:-${PLATFORM_DIR}/gitops}"
    local BACKUPS_ROOT="${BACKUPS_DIR:-${PLATFORM_DIR}/backups}"
    local LOGS_DIR="${LOGS_DIR:-${PLATFORM_DIR}/logs}"
    local RETENTION_DAYS="${RETENTION_DAYS:-30}"
    local TIMESTAMP
    TIMESTAMP=$(date +%Y%m%d_%H%M%S)
    # ─── Perfil (misma nomenclatura que el instalador) ───
    echo ""
    colorize "yellow" "    Selecciona el PERFIL del backup:"
    echo "      1) Cliente ERPNext"
    echo "      2) Maesred ERPNext"
    echo "      3) Maesred Energy"
    echo "      4) Maesred + Energy"
    echo "      5) Solo Frappe"
    echo "      0) General / otro"
    echo ""
    read -rp "    👉 Perfil [4]: " PERFIL
    PERFIL="${PERFIL:-4}"
    case "$PERFIL" in
        1) PERFIL_SLUG="1_cliente_erpnext" ;;
        2) PERFIL_SLUG="2_maesred_erpnext" ;;
        3) PERFIL_SLUG="3_maesred_energy" ;;
        4) PERFIL_SLUG="4_maesred_mas_energy" ;;
        5) PERFIL_SLUG="5_solo_frappe" ;;
        0) PERFIL_SLUG="0_general" ;;
        *) error "Perfil inválido."; return 1 ;;
    esac
    local PROFILE_DIR="${BACKUPS_ROOT}/${PERFIL_SLUG}"
    local BACKUP_DIR="${PROFILE_DIR}/${TIMESTAMP}"
    mkdir -p "$PROFILE_DIR" "$BACKUP_DIR" "$LOGS_DIR"
    # ─── Configuración del sitio ───
    local SITE_NAME="" DB_PASSWORD="" ADMIN_PASSWORD=""
    if [[ -f "$GITOPS_DIR/erpnext.env" ]]; then
        SITE_NAME=$(grep "^SITE_NAME=" "$GITOPS_DIR/erpnext.env" | cut -d '=' -f2-)
        DB_PASSWORD=$(grep "^DB_PASSWORD=" "$GITOPS_DIR/erpnext.env" | cut -d '=' -f2-)
        ADMIN_PASSWORD=$(grep "^ADMIN_PASSWORD=" "$GITOPS_DIR/erpnext.env" | cut -d '=' -f2-)
    fi
    [[ -z "$SITE_NAME" ]] && SITE_NAME=$(get_active_site 2>/dev/null || echo "")
    read -rp "    🌐 Nombre del sitio [${SITE_NAME:-localhost}]: " input_site
    SITE_NAME="${input_site:-$SITE_NAME}"; SITE_NAME="${SITE_NAME:-localhost}"
    if [[ -z "$DB_PASSWORD" ]]; then read -s -rp "    🔒 Contraseña MariaDB (root): " DB_PASSWORD; echo ""; fi
    [[ -z "$SITE_NAME" || -z "$DB_PASSWORD" ]] && { error "SITE_NAME y DB_PASSWORD son obligatorios."; return 1; }
    # ─── Contenedores + disco ───
    if ! docker compose --project-name erpnext ps 2>/dev/null | grep -q "Up"; then
        error "Los contenedores de ERPNext no están corriendo."; return 1
    fi
    local AVAIL_KB AVAIL_GB
    AVAIL_KB=$(df --output=avail -k "$BACKUPS_ROOT" 2>/dev/null | tail -1 | tr -d ' ')
    AVAIL_GB=$(( ${AVAIL_KB:-0} / 1024 / 1024 ))
    if (( AVAIL_GB < 2 )); then
        warning "Solo ${AVAIL_GB} GB libres en ${BACKUPS_ROOT}."
        if ! confirm "¿Continuar?"; then warning "Backup cancelado."; return 0; fi
    fi
    echo ""
    info "Perfil:  $PERFIL_SLUG"
    info "Sitio:   $SITE_NAME"
    info "Destino: $BACKUP_DIR"
    if ! confirm "¿Deseas continuar"; then warning "Backup cancelado."; return 0; fi
    # ─── bench backup --with-files ───
    section_header "⏳ BACKUP CON BENCH"
    docker compose --project-name erpnext exec -T backend \
        bench --site "$SITE_NAME" backup --with-files || { error "Falló bench backup."; return 1; }
    local C_BAK="/home/frappe/frappe-bench/sites/${SITE_NAME}/private/backups"
    local DB_IN_CONTAINER
    DB_IN_CONTAINER=$(docker compose --project-name erpnext exec -T backend \
        bash -c "ls -t ${C_BAK}/*-database.sql.gz 2>/dev/null | head -n 1" | tr -d '\r')
    if [[ -z "$DB_IN_CONTAINER" || "$DB_IN_CONTAINER" == *"*"* ]]; then
        error "No se encontró el backup de BD generado."; return 1
    fi
    local TS_BENCH
    TS_BENCH=$(basename "$DB_IN_CONTAINER" | cut -d- -f1)
    section_header "📥 COPIANDO ARTEFACTOS AL HOST"
    local CID
    CID=$(docker compose --project-name erpnext ps -q backend)
    docker compose --project-name erpnext exec -T backend bash -c \
        "mkdir -p /tmp/backup_export && cp ${C_BAK}/${TS_BENCH}* /tmp/backup_export/ 2>/dev/null"
    docker cp "${CID}:/tmp/backup_export/." "$BACKUP_DIR/" || { error "No se pudieron copiar los artefactos."; return 1; }
    docker compose --project-name erpnext exec -T backend rm -rf /tmp/backup_export
    # ─── Apps personalizadas (tar) ───
    section_header "📦 APPS PERSONALIZADAS"
    local BASE_APPS=" frappe erpnext crm hrms print_designer builder blog payments "
    local ALL_APPS CUSTOM_APPS=""
    ALL_APPS=$(docker compose --project-name erpnext exec -T backend \
        bash -c "ls -d /home/frappe/frappe-bench/apps/*/ 2>/dev/null | xargs -n1 basename | tr -d '\r'" || echo "")
    local app
    for app in $ALL_APPS; do
        [[ "$BASE_APPS" == *" $app "* ]] && continue
        CUSTOM_APPS="$CUSTOM_APPS $app"
        info "   🔹 $app"
    done
    CUSTOM_APPS=$(echo $CUSTOM_APPS)
    if [[ -n "$CUSTOM_APPS" ]]; then
        docker compose --project-name erpnext exec -T backend bash -c "
            cd /home/frappe/frappe-bench/apps
            tar czf /tmp/custom_apps_${TIMESTAMP}.tar.gz \
                --exclude='.git' --exclude='node_modules' --exclude='__pycache__' --exclude='*.pyc' \
                ${CUSTOM_APPS} 2>/dev/null" || true
        docker cp "${CID}:/tmp/custom_apps_${TIMESTAMP}.tar.gz" \
            "$BACKUP_DIR/custom_apps_${TIMESTAMP}.tar.gz" 2>/dev/null || warning "No se pudo copiar el tar de apps."
        docker compose --project-name erpnext exec -T backend rm -f "/tmp/custom_apps_${TIMESTAMP}.tar.gz"
    else
        info "Sin apps personalizadas."
    fi
    # ─── Volúmenes (apps / sites-assets / sites) ───
    section_header "📦 VOLÚMENES"
    docker image inspect alpine >/dev/null 2>&1 || docker pull alpine >/dev/null 2>&1
    local vol
    for vol in erpnext_apps erpnext_sites-assets erpnext_sites; do
        local out="$BACKUP_DIR/${vol}_${TIMESTAMP}.tar.gz"
        if docker run --rm -v "${vol}:/data:ro" -v "${BACKUP_DIR}:/backup" alpine \
            tar czf "/backup/$(basename "$out")" \
                --exclude='*/node_modules' --exclude='*/node_modules/*' \
                --exclude='*/.git' --exclude='*/.git/*' \
                --exclude='*/__pycache__' --exclude='*/__pycache__/*' \
                -C /data . 2>/dev/null; then
            success "✅ ${vol} ($(numfmt --to=iec $(stat -c%s "$out" 2>/dev/null || echo 0)))"
        else
            warning "No se pudo respaldar ${vol}."
        fi
    done
    # ─── Dump directo MariaDB ───
    section_header "🗄️  DUMP DIRECTO MARIADB"
    local dump="$BACKUP_DIR/mariadb_full_dump_${TIMESTAMP}.sql.gz"
    if docker compose --project-name erpnext exec -T db \
        mariadb-dump -u root -p"$DB_PASSWORD" --all-databases --single-transaction --routines 2>/dev/null \
        | gzip > "$dump" && gzip -t "$dump" 2>/dev/null; then
        success "Dump directo verificado ($(numfmt --to=iec $(stat -c%s "$dump")))"
    else
        warning "Dump directo no disponible (usa el backup de bench)."
        rm -f "$dump"
    fi
    # ─── Configuración (SIN secretos) ───
    section_header "📋 CONFIGURACIÓN (REDACTADA)"
    if [[ -f "$GITOPS_DIR/erpnext.env" ]]; then
        sed -E 's/^(DB_PASSWORD|ADMIN_PASSWORD)=.*/\1=***REDACTADO***/' \
            "$GITOPS_DIR/erpnext.env" > "$BACKUP_DIR/erpnext.env.redacted"
        success "erpnext.env redactado."
    fi
    [[ -f "$GITOPS_DIR/erpnext.yaml" ]] && cp "$GITOPS_DIR/erpnext.yaml" "$BACKUP_DIR/" 2>/dev/null
    # ─── MANIFIESTO (al final, sin contraseñas) ───
    section_header "📝 MANIFIESTO"
    local manifest="$BACKUP_DIR/MANIFEST.txt"
    {
        echo "=========================================="
        echo "  MAESRED ENERGY - BACKUP MANIFEST"
        echo "=========================================="
        echo "Fecha:      $(date '+%Y-%m-%d %H:%M:%S')"
        echo "Perfil:     $PERFIL_SLUG"
        echo "Sitio:      $SITE_NAME"
        echo "Timestamp:  $TIMESTAMP"
        echo ""
        echo "--- IMAGEN DOCKER ---"
        docker compose --project-name erpnext config 2>/dev/null | grep "image:" | head -1 | sed 's/^[[:space:]]*/  /'
        echo ""
        echo "--- APPS INSTALADAS EN EL SITIO ---"
        docker compose --project-name erpnext exec -T backend \
            bench --site "$SITE_NAME" list-apps 2>/dev/null | sed 's/^/  /'
        echo ""
        echo "--- APPS PERSONALIZADAS RESPALDADAS ---"
        for app in $CUSTOM_APPS; do echo "  - $app"; done
        echo ""
        echo "--- ARCHIVOS ---"
        ls -lh "$BACKUP_DIR/" | tail -n +2 | awk '{print "  " $9 " (" $5 ")"}'
        echo ""
        echo "--- CHECKSUMS (SHA256) ---"
        local f
        for f in "$BACKUP_DIR"/*.tar.gz "$BACKUP_DIR"/*.sql.gz; do
            [[ -f "$f" ]] || continue
            echo "  $(sha256sum "$f" | cut -d' ' -f1)  $(basename "$f")"
        done
        echo ""
        echo "--- CREDENCIALES ---"
        echo "  NO se incluyen en el backup. Usar el gestor de secretos."
        echo "  (Administrator y root de MariaDB: rotar tras cada restauración si aplica)"
    } > "$manifest"
    success "Manifiesto creado."
    # ─── Hardlinks planos para el instalador ───
    section_header "🔗 ENLACES PARA RESTAURACIÓN"
    local f
    for f in "$BACKUP_DIR"/*-database.sql.gz "$BACKUP_DIR"/*-files.tar "$BACKUP_DIR"/*-private-files.tar; do
        [[ -f "$f" ]] || continue
        ln -f "$f" "$PROFILE_DIR/$(basename "$f")" 2>/dev/null || cp -f "$f" "$PROFILE_DIR/"
    done
    success "Último backup enlazado en: $PROFILE_DIR/"
    # ─── Retención (solo carpetas de fecha, NO toca perfiles) ───
    section_header "🧹 RETENCIÓN (${RETENTION_DAYS} días)"
    find "$PROFILE_DIR" -maxdepth 1 -type d -name '20*' -mtime +"$RETENTION_DAYS" \
        -exec sh -c 'echo "  eliminando: $1"; rm -rf "$1"' _ {} \; 2>/dev/null
    success "Retención aplicada."
    # ─── Resumen ───
    section_header "✅ BACKUP COMPLETADO"
    info "📁 Directorio: $BACKUP_DIR"
    ls -lh "$BACKUP_DIR/" | tail -n +2 | awk '{print "       " $9 " (" $5 ")"}'
    info "💾 Tamaño total: $(du -sh "$BACKUP_DIR/" 2>/dev/null | cut -f1)"
    info "🔐 Recuerda: el paquete contiene datos del negocio. Guárdalo cifrado y fuera del servidor."
    [[ -n "$SITE_NAME" && "$SITE_NAME" != "localhost" ]] && set_active_site "$SITE_NAME" 2>/dev/null || true
    echo ""
    read -rp "    Presiona ENTER para volver al menú principal..."
    return 0
}