#!/usr/bin/env bash
# =============================================================================
# MÓDULO: Descarga e Instalación de ERPNext 16 Suite (versión definitiva)
# =============================================================================
module_install() {
  # ─── Desactivar flags estrictas durante la instalación ───
  set +e
  set +u
  set +o pipefail
  section_header "⬇️  DESCARGA E INSTALACIÓN DE ERPNext 16 Suite"
  # ─── Rutas de la plataforma (con fallback defensivo) ───
  local PLATFORM_DIR="${PLATFORM_DIR:-/home/maesred/plataforma/frappe}"
  local GITOPS_DIR="${GITOPS_DIR:-${PLATFORM_DIR}/gitops}"
  local BUILD_DIR="${BUILD_DIR:-${PLATFORM_DIR}/build}"
  local LOGS_DIR="${LOGS_DIR:-${PLATFORM_DIR}/logs}"
  local FRAPPE_DOCKER_DIR="${BUILD_DIR}/frappe_docker"
  # ─── Directorio de logs ───
  mkdir -p "$LOGS_DIR"
  local LOG_FILE="$LOGS_DIR/install_$(date +%Y%m%d_%H%M%S).log"
  info "📝 Log de instalación: $LOG_FILE"
  exec > >(tee -a "$LOG_FILE") 2>&1
  local DOCKER_USER="linelrodelo"
  local IMAGE_NAME="erpnext16_suite"
  local MAX_RETRIES=3
  # ─── Inputs ───
  read -rp "    📦 Versión de la SUITE a instalar (ej: 1.0.2): " VERSION
  VERSION=$(echo "$VERSION" | tr '[:upper:]' '[:lower:]')
  local IMAGE="${DOCKER_USER}/${IMAGE_NAME}:V${VERSION}"

  # ─── Perfil de instalación (E6.4) ───
  echo ""
  colorize "yellow" "    Selecciona el PERFIL de instalación:"
  echo "      1) Cliente ERPNext            (ERPNext + apps, sin Maesred Energy)"
  echo "      2) Maesred ERPNext            (ERPNext para la empresa, sin Energy)"
  echo "      3) Maesred Energy             (solo la app, servidor dedicado)"
  echo "      4) Maesred + Energy           (ERPNext + Maesred Energy)   [www.maesred.com]"
  echo "      5) Solo Frappe                (desarrollo de apps)"
  echo "      6) Laboratorio 17025          (Frappe + Lab 17025, sin ERPNext)"
  echo ""
  read -rp "    👉 Perfil [4]: " PERFIL
  PERFIL="${PERFIL:-4}"
  case "$PERFIL" in
    1) PERFIL_NOMBRE="Cliente ERPNext";   PERFIL_SLUG="cliente_erpnext";    DEFAULT_ERPNEXT=y; DEFAULT_MAESRED=n; DEFAULT_LAB17025=n; DEFAULT_DEV_MODE=0; DEFAULT_SCHEDULER=y; DEFAULT_MQTT_WORKER=n ;;
    2) PERFIL_NOMBRE="Maesred ERPNext";   PERFIL_SLUG="maesred_erpnext";    DEFAULT_ERPNEXT=y; DEFAULT_MAESRED=n; DEFAULT_LAB17025=n; DEFAULT_DEV_MODE=0; DEFAULT_SCHEDULER=y; DEFAULT_MQTT_WORKER=n ;;
    3) PERFIL_NOMBRE="Maesred Energy";    PERFIL_SLUG="maesred_energy";     DEFAULT_ERPNEXT=n; DEFAULT_MAESRED=y; DEFAULT_LAB17025=n; DEFAULT_DEV_MODE=0; DEFAULT_SCHEDULER=n; DEFAULT_MQTT_WORKER=y ;;
    4) PERFIL_NOMBRE="Maesred + Energy";  PERFIL_SLUG="maesred_mas_energy"; DEFAULT_ERPNEXT=y; DEFAULT_MAESRED=y; DEFAULT_LAB17025=n; DEFAULT_DEV_MODE=0; DEFAULT_SCHEDULER=n; DEFAULT_MQTT_WORKER=y ;;
    5) PERFIL_NOMBRE="Solo Frappe";       PERFIL_SLUG="solo_frappe";        DEFAULT_ERPNEXT=n; DEFAULT_MAESRED=n; DEFAULT_LAB17025=n; DEFAULT_DEV_MODE=1; DEFAULT_SCHEDULER=y; DEFAULT_MQTT_WORKER=n ;;
    6) PERFIL_NOMBRE="Laboratorio 17025"; PERFIL_SLUG="lab17025";           DEFAULT_ERPNEXT=n; DEFAULT_MAESRED=n; DEFAULT_LAB17025=y; DEFAULT_DEV_MODE=0; DEFAULT_SCHEDULER=y; DEFAULT_MQTT_WORKER=n ;;
    *) error "Perfil inválido."; return 1 ;;
  esac
  info "Perfil seleccionado: ${PERFIL_NOMBRE} (${PERFIL})"

  # ─── Carpetas de backups por perfil (E6.4) ───
  local BACKUPS_ROOT="${PLATFORM_DIR}/backups"
  local PROFILE_DIRS=("1_cliente_erpnext" "2_maesred_erpnext" "3_maesred_energy" "4_maesred_mas_energy" "5_solo_frappe" "6_lab17025")
  local d
  for d in "${PROFILE_DIRS[@]}"; do mkdir -p "${BACKUPS_ROOT}/${d}"; done
  local BACKUP_DIR="${BACKUPS_ROOT}/${PERFIL}_${PERFIL_SLUG}"
  mkdir -p "$BACKUP_DIR"
  info "Carpeta de backups de este perfil: ${BACKUP_DIR}"
  info "  (deja ahí el *database*.sql.gz, *-files.tar y *-private-files.tar)"

  echo ""
  read -rp "    🌐 Dominio (ej: localhost): " SITE_NAME
  read -s -rp "    🔒 Contraseña MariaDB (root): " DB_PASSWORD
  echo ""
  read -s -rp "    🔒 Contraseña Administrator: " ADMIN_PASSWORD
  echo ""
  if [[ -z "$SITE_NAME" || -z "$DB_PASSWORD" || -z "$ADMIN_PASSWORD" ]]; then
    error "Todos los campos son obligatorios."
    read -rp "    Presiona ENTER para volver al menú..."
    set -e; set -u; set -o pipefail
    return 1
  fi

  # ─── ¿Restaurar backup del perfil? ───
  local RESTORE_BACKUP="n" DB_BACKUP="" PUB_BACKUP="" PRIV_BACKUP=""
  echo ""
  read -rp "    ♻️  ¿Restaurar un backup existente en este sitio? [y/N]: " RESTORE_BACKUP
  RESTORE_BACKUP=$(echo "${RESTORE_BACKUP:-n}" | tr '[:upper:]' '[:lower:]')
  if [[ "$RESTORE_BACKUP" == "y" ]]; then
    info "Contenido de ${BACKUP_DIR}:"
    ls -1 "$BACKUP_DIR" 2>/dev/null | sed 's/^/         /'
    DB_BACKUP=$(ls -1t "$BACKUP_DIR"/*database*.sql.gz 2>/dev/null | head -1)
    PUB_BACKUP=$(ls -1t "$BACKUP_DIR"/*-files.tar 2>/dev/null | grep -v private | head -1)
    PRIV_BACKUP=$(ls -1t "$BACKUP_DIR"/*private-files.tar 2>/dev/null | head -1)
    if [[ ! -f "$DB_BACKUP" ]]; then
      error "No se encontró *database*.sql.gz en ${BACKUP_DIR}"
      return 1
    fi
    info "DB:      ${DB_BACKUP##*/}"
    [[ -f "$PUB_BACKUP" ]]  && info "Públicos: ${PUB_BACKUP##*/}"
    [[ -f "$PRIV_BACKUP" ]] && info "Privados: ${PRIV_BACKUP##*/}"
    read -rp "    ¿Correcto? [Y/n]: " _ok
    _ok=$(echo "${_ok:-y}" | tr '[:upper:]' '[:lower:]')
    [[ "$_ok" != "y" ]] && { warning "Restauración cancelada (se instalará limpio)."; RESTORE_BACKUP="n"; }
  fi


  # ─── Selección de apps ───
  echo ""
  colorize "yellow" "    Selecciona las apps a activar en el sitio:"
  echo ""
  read -rp "    📦 ¿Instalar ERPNext? [Y/n]: " INSTALL_ERPNEXT
  read -rp "    📦 ¿Activar Frappe CRM? [y/N]: " INSTALL_CRM
  read -rp "    👥 ¿Activar Frappe HRMS? [y/N]: " INSTALL_HRMS
  read -rp "    📦 ¿Activar Frappe BLOG? [y/N]: " INSTALL_BLOG
  read -rp "    🖨️  ¿Activar Print Designer? [y/N]: " INSTALL_PRINT_DESIGNER
  read -rp "    🎨 ¿Activar Frappe Builder? [y/N]: " INSTALL_BUILDER
  read -rp "    ⚡ ¿Instalar Maesred Energy en el sitio? [y/N]: " INSTALL_MAESRED
  read -rp "    🔬 ¿Instalar Lab 17025 en el sitio? [y/N]: " INSTALL_LAB17025
  read -rp "    🌊 ¿Añadir servicio Flow persistente (flow-server)? [auto]: " FLOW_SERVER

  INSTALL_ERPNEXT=$(echo "${INSTALL_ERPNEXT:-$DEFAULT_ERPNEXT}" | tr '[:upper:]' '[:lower:]')
  INSTALL_MAESRED=$(echo "${INSTALL_MAESRED:-$DEFAULT_MAESRED}" | tr '[:upper:]' '[:lower:]')
  INSTALL_LAB17025=$(echo "${INSTALL_LAB17025:-$DEFAULT_LAB17025}" | tr '[:upper:]' '[:lower:]')
  DEV_MODE="${DEV_MODE:-$DEFAULT_DEV_MODE}"
  ENABLE_SCHEDULER="${ENABLE_SCHEDULER:-$DEFAULT_SCHEDULER}"
  MQTT_WORKER="${MQTT_WORKER:-$DEFAULT_MQTT_WORKER}"
  INSTALL_CRM=$(echo "$INSTALL_CRM" | tr '[:upper:]' '[:lower:]')
  INSTALL_HRMS=$(echo "$INSTALL_HRMS" | tr '[:upper:]' '[:lower:]')
  INSTALL_BLOG=$(echo "$INSTALL_BLOG" | tr '[:upper:]' '[:lower:]')
  INSTALL_PRINT_DESIGNER=$(echo "$INSTALL_PRINT_DESIGNER" | tr '[:upper:]' '[:lower:]')
  INSTALL_BUILDER=$(echo "$INSTALL_BUILDER" | tr '[:upper:]' '[:lower:]')
  # Flow: por defecto sí si el sitio lleva Lab 17025; se puede forzar con y/n
  if [[ -z "${FLOW_SERVER:-}" ]]; then
    if [[ "$INSTALL_LAB17025" == "y" ]]; then FLOW_SERVER="y"; else FLOW_SERVER="n"; fi
  fi
  FLOW_SERVER=$(echo "$FLOW_SERVER" | tr '[:upper:]' '[:lower:]')
  # ─── Resumen ───
  echo ""
  section_header "📋 RESUMEN"
  info "Imagen:   ${IMAGE}"
  info "Sitio:    ${SITE_NAME}"
  info "Apps:"
  [[ "$INSTALL_ERPNEXT" == "y" ]]        && info "  ✅ ERPNext"
  [[ "$INSTALL_CRM" == "y" ]]            && info "  ✅ CRM"
  [[ "$INSTALL_HRMS" == "y" ]]           && info "  ✅ HRMS"
  [[ "$INSTALL_BLOG" == "y" ]]           && info "  ✅ Blog"
  [[ "$INSTALL_PRINT_DESIGNER" == "y" ]] && info "  ✅ Print Designer"
  [[ "$INSTALL_BUILDER" == "y" ]]        && info "  ✅ Builder"
  [[ "$INSTALL_MAESRED" == "y" ]]        && info "  ✅ Maesred Energy"
  [[ "$INSTALL_LAB17025" == "y" ]]       && info "  ✅ Lab 17025"
  info "Developer mode: ${DEV_MODE} | Scheduler: ${ENABLE_SCHEDULER} | Worker MQTT: ${MQTT_WORKER}"
  echo ""

  if ! confirm "¿Confirmas"; then
    set -e; set -u; set -o pipefail
    return 0
  fi
  # ─── Preparar entorno ───
  section_header "🔧 PREPARANDO ENTORNO"
  info "Plataforma: $PLATFORM_DIR"
  mkdir -p "$GITOPS_DIR" "$BUILD_DIR" "$LOGS_DIR"
  if [[ -d "$FRAPPE_DOCKER_DIR" ]]; then
    info "Eliminando frappe_docker anterior en $FRAPPE_DOCKER_DIR..."
    rm -rf "$FRAPPE_DOCKER_DIR"
  fi
  info "Clonando frappe_docker en $FRAPPE_DOCKER_DIR..."
  git clone --depth 1 https://github.com/frappe/frappe_docker.git "$FRAPPE_DOCKER_DIR" 2>&1 | tail -2
  success "frappe_docker clonado."
  # ─── Crear override con volúmenes compartidos ───
  section_header "📝 CREANDO COMPOSE.CUSTOM.YAML"
  cat > "$GITOPS_DIR/compose.custom.yaml" <<'EOF'
services:
  backend:
    volumes:
      - sites:/home/frappe/frappe-bench/sites
      - sites-assets:/home/frappe/frappe-bench/assets
      - apps:/home/frappe/frappe-bench/apps
  configurator:
    volumes:
      - sites:/home/frappe/frappe-bench/sites
      - sites-assets:/home/frappe/frappe-bench/assets
      - apps:/home/frappe/frappe-bench/apps
  frontend:
    volumes:
      - sites:/home/frappe/frappe-bench/sites
      - sites-assets:/home/frappe/frappe-bench/assets
      - apps:/home/frappe/frappe-bench/apps
volumes:
  sites:
  sites-assets:
  apps:
EOF
  # ─── Añadir servicio MQTT Worker (IoT) sólo en perfiles Maesred ───
  if [[ "$MQTT_WORKER" == "y" ]]; then
  cat >> "$GITOPS_DIR/compose.custom.yaml" <<EOF
  mqtt-worker:
    image: \${CUSTOM_IMAGE}:\${CUSTOM_TAG}
    container_name: maesred-mqtt-worker
    env_file:
      - \${GITOPS_DIR}/erpnext.env
    volumes:
      - sites:/home/frappe/frappe-bench/sites
      - sites-assets:/home/frappe/frappe-bench/assets
      - apps:/home/frappe/frappe-bench/apps
    working_dir: /home/frappe/frappe-bench/sites
    entrypoint: ["/home/frappe/frappe-bench/env/bin/python", "-m", "frappe.utils.bench_helper"]
    command:
      - "frappe"
      - "--site"
      - "\${MQTT_SITE:-energy.maesred.com}"
      - "execute"
      - "frappe.get_attr('maesred_energy.scripts.mqtt_worker.run')()"
    restart: unless-stopped
    stop_signal: SIGTERM
    stop_grace_period: 30s
    networks:
      - erpnext_default
networks:
  erpnext_default:
    external: true
EOF
  success "Fase 2: Servicio MQTT Worker añadido."
  else
    info "Sin worker MQTT (perfil sin Maesred Energy)."
  fi

  # ─── Servicio Flow persistente (override propio) ───
  if [[ "${FLOW_SERVER:-n}" == "y" ]]; then
    cat > "$GITOPS_DIR/compose.flow.yaml" <<'EOF'
services:
  flow-server:
    image: ${CUSTOM_IMAGE}:${CUSTOM_TAG}
    container_name: erpnext-flow-server
    restart: unless-stopped
    command: ["bench", "flow-server", "serve"]
    environment:
      FLOW_SERVER_MANAGER: supervisor
    volumes:
      - sites:/home/frappe/frappe-bench/sites
      - sites-assets:/home/frappe/frappe-bench/assets
      - apps:/home/frappe/frappe-bench/apps
      - flow-runtime:/home/frappe/frappe-bench/flow-server
    depends_on:
      backend:
        condition: service_started
    healthcheck:
      test: ["CMD-SHELL", "test -S /home/frappe/frappe-bench/flow-server/flow.sock || exit 1"]
      interval: 30s
      timeout: 5s
      retries: 3
  backend:
    volumes:
      - flow-runtime:/home/frappe/frappe-bench/flow-server
  queue-short:
    volumes:
      - flow-runtime:/home/frappe/frappe-bench/flow-server
  queue-long:
    volumes:
      - flow-runtime:/home/frappe/frappe-bench/flow-server
  scheduler:
    volumes:
      - flow-runtime:/home/frappe/frappe-bench/flow-server
volumes:
  flow-runtime:
EOF
    # El volumen nace root:root y flow-server corre como frappe (uid 1000)
    docker run --rm -v erpnext_flow-runtime:/d alpine chown -R 1000:0 /d >/dev/null 2>&1 || true
    success "Fase 2b: Servicio Flow persistente añadido (compose.flow.yaml)."
  else
    info "Sin flow-server (sitio sin Lab 17025 o desactivado)."
  fi

  # ─── Flags de instalación de apps ───
  local INSTALL_FLAGS=""
  [[ "$INSTALL_ERPNEXT" == "y" ]]         && INSTALL_FLAGS="$INSTALL_FLAGS --install-app erpnext"
  [[ "$INSTALL_CRM" == "y" ]]             && INSTALL_FLAGS="$INSTALL_FLAGS --install-app crm"
  [[ "$INSTALL_HRMS" == "y" ]]            && INSTALL_FLAGS="$INSTALL_FLAGS --install-app hrms"
  [[ "$INSTALL_PRINT_DESIGNER" == "y" ]]  && INSTALL_FLAGS="$INSTALL_FLAGS --install-app print_designer"
  [[ "$INSTALL_BUILDER" == "y" ]]         && INSTALL_FLAGS="$INSTALL_FLAGS --install-app builder"
  [[ "$INSTALL_BLOG" == "y" ]]            && INSTALL_FLAGS="$INSTALL_FLAGS --install-app blog"
  # E6.4: la imagen incluye maesred_energy -> se instala en el sitio
  [[ "${INSTALL_MAESRED:-y}" == "y" ]]    && INSTALL_FLAGS="$INSTALL_FLAGS --install-app maesred_energy"
  [[ "${INSTALL_LAB17025:-n}" == "y" ]]   && INSTALL_FLAGS="$INSTALL_FLAGS --install-app lab17025"
  # ─── .env ───
  cat << EOF > "$GITOPS_DIR/erpnext.env"
FRAPPE_VERSION=version-16
ERPNEXT_VERSION=version-16
CUSTOM_IMAGE=${DOCKER_USER}/${IMAGE_NAME}
CUSTOM_TAG=V${VERSION}
PULL_POLICY=if_not_present
DB_PASSWORD=${DB_PASSWORD}
ADMIN_PASSWORD=${ADMIN_PASSWORD}
SITE_NAME=${SITE_NAME}
MQTT_SITE=${MQTT_SITE:-$SITE_NAME}
EOF
  success "erpnext.env creado."
  # ─── Generar compose ───
  section_header "🔧 GENERANDO ERPNext.YAML"
  local FLOW_FILES=()
  if [[ "${FLOW_SERVER:-n}" == "y" && -f "$GITOPS_DIR/compose.flow.yaml" ]]; then
    FLOW_FILES=(-f "$GITOPS_DIR/compose.flow.yaml")
  fi
  if ! docker compose --project-name erpnext \
    --env-file "$GITOPS_DIR/erpnext.env" \
    -f "$FRAPPE_DOCKER_DIR/compose.yaml" \
    -f "$FRAPPE_DOCKER_DIR/overrides/compose.mariadb.yaml" \
    -f "$FRAPPE_DOCKER_DIR/overrides/compose.redis.yaml" \
    -f "$FRAPPE_DOCKER_DIR/overrides/compose.noproxy.yaml" \
    -f "$GITOPS_DIR/compose.custom.yaml" \
    ${FLOW_FILES[@]+"${FLOW_FILES[@]}"} \
    config > "$GITOPS_DIR/erpnext.yaml" 2>/dev/null; then
      error "Falló la generación del compose.yaml. Revisa la sintaxis del .env o los overrides."
      read -rp "    Presiona ENTER para volver al menú..."
      set -e; set -u; set -o pipefail
      return 1
  fi
  # Validar que el archivo no esté vacío
  if [[ ! -s "$GITOPS_DIR/erpnext.yaml" ]]; then
      error "El archivo erpnext.yaml se generó vacío debido a un error de validación de Docker."
      error "💡 Revisa que PULL_POLICY en el .env sea 'if_not_present' (con guiones bajos)."
      read -rp "    Presiona ENTER para volver al menú..."
      set -e; set -u; set -o pipefail
      return 1
  fi
  success "erpnext.yaml generado."
  # ─── Pull imagen ───
  section_header "📥 VERIFICANDO / DESCARGANDO IMAGEN"
  if docker image inspect "$IMAGE" > /dev/null 2>&1; then
      info "✅ La imagen $IMAGE ya existe localmente. Se omitirá la descarga."
  else
      info "Imagen no encontrada localmente. Intentando descargar desde Docker Hub..."
      local retry_count=0
      while [[ $retry_count -lt $MAX_RETRIES ]]; do
          info "Intento $((retry_count + 1))/$MAX_RETRIES..."
          if docker pull "$IMAGE" > /dev/null 2>&1; then
              success "Imagen descargada exitosamente."
              break
          fi
          retry_count=$((retry_count + 1))
          [[ $retry_count -lt $MAX_RETRIES ]] && { warning "Reintentando en 10s..."; sleep 10; }
      done
      if [[ $retry_count -eq $MAX_RETRIES ]]; then
          error "No se pudo descargar la imagen después de $MAX_RETRIES intentos."
          error "💡 Si la imagen es de uso local, asegúrate de haber ejecutado el script de Build primero."
          read -rp "    Presiona ENTER para volver al menú..."
          set -e; set -u; set -o pipefail
          return 1
      fi
  fi
  # ─── Verificar app Lab 17025 en la imagen ───
  if [[ "$INSTALL_LAB17025" == "y" ]]; then
    if ! docker run --rm "$IMAGE" test -d /home/frappe/frappe-bench/apps/lab17025 2>/dev/null; then
      error "lab17025 no está en la imagen $IMAGE. Reconstruye con build.sh --all."
      read -rp "    Presiona ENTER para volver al menú..."
      set -e; set -u; set -o pipefail
      return 1
    fi
    success "lab17025 presente en la imagen."
  fi
  # ─── Iniciar contenedores ───
  section_header "🚀 INICIANDO CONTENEDORES"
  docker compose --project-name erpnext -f "$GITOPS_DIR/erpnext.yaml" up -d --no-build
  info "Esperando 30s a que arranquen..."
  sleep 30
  # ─── Esperar DB ───
  section_header "🗄️  ESPERANDO MARIADB"
  local db_wait=0
  while ! docker compose --project-name erpnext exec -T db \
    mariadb -u root -p"$DB_PASSWORD" -e "SELECT 1" > /dev/null 2>&1; do
    if [[ $db_wait -ge 300 ]]; then
      error "Timeout esperando MariaDB (>5 min)."
      read -rp "    Presiona ENTER para volver al menú..."
      set -e; set -u; set -o pipefail
      return 1
    fi
    info "  Esperando... ($db_wait/300s)"
    sleep 15
    db_wait=$((db_wait + 15))
  done
  success "MariaDB lista."
  # ─── Crear sitio ───
  section_header "🏗️  CREANDO SITIO"
  info "Sitio: $SITE_NAME"
  info "Apps: $INSTALL_FLAGS"
  echo ""
  if ! docker compose --project-name erpnext exec backend \
    bench new-site --mariadb-user-host-login-scope=% \
    --db-root-username root \
    --db-root-password "$DB_PASSWORD" \
    --db-host db \
    $INSTALL_FLAGS \
    --admin-password "$ADMIN_PASSWORD" \
    "$SITE_NAME"; then
    error "Falló la creación del sitio."
    read -rp "    Presiona ENTER para volver al menú..."
    set -e; set -u; set -o pipefail
    return 1
  fi
  success "Sitio '$SITE_NAME' creado."

  # ─── Restaurar backup (si se pidió) ───
  if [[ "$RESTORE_BACKUP" == "y" ]]; then
    section_header "♻️  RESTAURANDO BACKUP"
    local CID
    CID=$(docker compose --project-name erpnext ps -q backend)
    local C_BAK="/home/frappe/frappe-bench/sites/${SITE_NAME}/private/backups"
    docker compose --project-name erpnext exec -T backend mkdir -p "$C_BAK"
    docker cp "$DB_BACKUP" "${CID}:${C_BAK}/$(basename "$DB_BACKUP")" || { error "No se pudo copiar el backup de BD."; return 1; }
    [[ -f "$PUB_BACKUP" ]]  && docker cp "$PUB_BACKUP"  "${CID}:${C_BAK}/$(basename "$PUB_BACKUP")"
    [[ -f "$PRIV_BACKUP" ]] && docker cp "$PRIV_BACKUP" "${CID}:${C_BAK}/$(basename "$PRIV_BACKUP")"
    local RESTORE_ARGS=()
    [[ -f "$PUB_BACKUP" ]]  && RESTORE_ARGS+=(--with-public-files  "${C_BAK}/$(basename "$PUB_BACKUP")")
    [[ -f "$PRIV_BACKUP" ]] && RESTORE_ARGS+=(--with-private-files "${C_BAK}/$(basename "$PRIV_BACKUP")")
    if ! docker compose --project-name erpnext exec -T backend \
      bench --site "$SITE_NAME" restore "${C_BAK}/$(basename "$DB_BACKUP")" "${RESTORE_ARGS[@]}"; then
      error "Falló la restauración. Revisa el backup y el log."
      return 1
    fi


    # ⚠️ La encryption_key NO viene en la BD: se toma del *-site_config_backup.json
    local CFG_BACKUP EKEY NKEY
    CFG_BACKUP=$(ls -1t "$BACKUP_DIR"/*site_config_backup.json 2>/dev/null | head -1)
    if [[ -f "$CFG_BACKUP" ]]; then
      EKEY=$(python3 -c "import json,sys;print(json.load(open(sys.argv[1])).get('encryption_key',''))" "$CFG_BACKUP")
      NKEY=$(python3 -c "import json,sys;print(json.load(open(sys.argv[1])).get('maesred_node_red_api_key',''))" "$CFG_BACKUP")
      if [[ -n "$EKEY" ]]; then
        docker compose --project-name erpnext exec -T backend \
          bench --site "$SITE_NAME" set-config encryption_key "$EKEY"
        success "encryption_key del backup aplicada (descifran los campos Password)."
      else
        warning "El backup no trae encryption_key: los campos cifrados no descifrarán."
      fi
      [[ -n "$NKEY" ]] && docker compose --project-name erpnext exec -T backend \
        bench --site "$SITE_NAME" set-config maesred_node_red_api_key "$NKEY"
    else
      warning "Sin *-site_config_backup.json: no se pudo aplicar la encryption_key."
    fi


    docker compose --project-name erpnext exec -T backend bench --site "$SITE_NAME" migrate || warning "migrate con warnings."
    docker compose --project-name erpnext exec -T backend bench --site "$SITE_NAME" clear-cache || true
    success "Backup restaurado ✅ (la contraseña de Administrator pasa a ser la del backup)"
  fi


  # ⭐ Registrar sitio activo
  if set_active_site "$SITE_NAME"; then
      success "Sitio activo registrado en: $ACTIVE_SITE_FILE"
  fi
  # ─── Scheduler (OFF por defecto hasta verificar E6.4) + developer_mode 0 ───
  if [[ "${ENABLE_SCHEDULER:-n}" == "y" ]]; then
    info "Habilitando scheduler (autorizado)..."
    docker compose --project-name erpnext exec backend \
      bench --site "$SITE_NAME" enable-scheduler
  else
    info "Scheduler OFF (regla E5.20: se enciende tras verificar E6.4)"
  fi
  info "developer_mode = ${DEV_MODE:-0} (E5.7: 0 en producción)"
  docker compose --project-name erpnext exec backend \
    bench --site "$SITE_NAME" set-config developer_mode "${DEV_MODE:-0}"
  docker compose --project-name erpnext exec backend \
    bench --site "$SITE_NAME" clear-cache
  success "Scheduler y developer_mode configurados."
  # ─── Flow: el servicio flow-server pasa a ser el dueño del daemon ───
  if [[ "${FLOW_SERVER:-n}" == "y" ]]; then
    info "Configurando Flow (flow_server_manager=supervisor)..."
    docker compose --project-name erpnext exec -T backend \
      bench set-config -g flow_server_manager supervisor || warning "No se pudo fijar flow_server_manager."
    docker compose --project-name erpnext exec -T backend \
      bench set-config -g flow_server_url http://backend:8000 || warning "No se pudo fijar flow_server_url."
    success "Flow configurado (servicio persistente)."
  fi
  # ─── Compilar assets ───
  section_header "🔨 COMPILANDO ASSETS (bench build)"
  info "Esto puede tardar 2-5 minutos la primera vez..."
  if ! docker compose --project-name erpnext exec backend bench build; then
    warning "bench build tuvo warnings. Continuando..."
  fi
  success "Assets compilados."
  # ─── Crear symlinks sin hash ───
  section_header "🔗 CREANDO SYMLINKS PARA NGINX"
  docker compose --project-name erpnext exec -T frontend bash -c '
  cd /home/frappe/frappe-bench/assets/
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
  echo "✅ Symlinks creados: $count"
  '
  success "Symlinks OK"
  # ─── Reiniciar frontend ───
  section_header "♻️  REINICIANDO FRONTEND"
  docker compose --project-name erpnext restart frontend
  sleep 10
  success "Frontend reiniciado."
  # ─── Verificación final ───
  section_header "🔍 VERIFICACIÓN FINAL"
  local be_hash fe_hash http_status be_files fe_files
  be_hash=$(docker compose --project-name erpnext exec -T backend \
    cat /home/frappe/frappe-bench/sites/assets/assets.json 2>/dev/null | \
    grep -oP 'website.bundle.\K[A-Z0-9]+' | head -1)
  fe_hash=$(docker compose --project-name erpnext exec -T frontend \
    cat /home/frappe/frappe-bench/sites/assets/assets.json 2>/dev/null | \
    grep -oP 'website.bundle.\K[A-Z0-9]+' | head -1)
  http_status=$(curl -s -o /dev/null -w "%{http_code}" \
    "http://localhost:8080/assets/frappe/dist/css/website.bundle.css" 2>/dev/null || echo "000")
  be_files=$(docker compose --project-name erpnext exec -T backend \
    ls /home/frappe/frappe-bench/assets/ 2>/dev/null | wc -l)
  fe_files=$(docker compose --project-name erpnext exec -T frontend \
    ls /home/frappe/frappe-bench/assets/ 2>/dev/null | wc -l)
  echo ""
  info "Backend hash:       ${be_hash:-N/A}"
  info "Frontend hash:      ${fe_hash:-N/A}"
  info "HTTP /assets/:      ${http_status}"
  info "Backend carpetas:   ${be_files}"
  info "Frontend carpetas:  ${fe_files}"
  echo ""
  if [[ "$be_hash" == "$fe_hash" && -n "$be_hash" && "$http_status" == "200" ]]; then
    success "✅ Assets sincronizados correctamente en las 3 capas."
  else
    warning "⚠️  Algo no está bien. Revisar con [10] Check Assets."
  fi
  # ─── Resumen final ───
  section_header "🎉 ¡INSTALACIÓN COMPLETADA!"
  echo ""
  colorize "green" "    ╔═══════════════════════════════════════════════════════════╗"
  colorize "green" "    ║  ✅ ERPNext 16 instalado exitosamente                     ║"
  colorize "green" "    ╚═══════════════════════════════════════════════════════════╝"
  echo ""
  info "📍  Acceso:       http://${SITE_NAME}:8080"
  info "👤  Usuario:      Administrator"
  info "🔑  Contraseña:   ${ADMIN_PASSWORD}"
  info "📝  Log completo: $LOG_FILE"
  echo ""
  info "💡 Próximos pasos:"
  info "   1. Crea apps con la opción [8] del menú"
  info "   2. Restaura backups con la opción [5]"
  info "   3. Desarrolla con el menú [11] (Dev Menu)"
  echo ""
  # ─── Reactivar flags estrictas ───
  set -e
  set -u
  set -o pipefail
  read -rp "    Presiona ENTER para volver al menú principal..."
}
# =============================================================================
# MÓDULO: Segundo sitio en un stack ya instalado (E6.4)
# Añadir en el menú principal como opción [6] -> module_segundo_sitio
# =============================================================================
module_segundo_sitio() {
  set +e; set +u; set +o pipefail
  section_header "➕ SEGUNDO SITIO (stack existente)"
  local GITOPS_DIR="${GITOPS_DIR:-${PLATFORM_DIR}/frappe/gitops}"
  local ENV_FILE="${GITOPS_DIR}/erpnext.env"
  local COMPOSE_FILE="${GITOPS_DIR}/erpnext.yaml"
  [[ -f "$ENV_FILE" ]]     || { error "No existe $ENV_FILE"; return 1; }
  [[ -f "$COMPOSE_FILE" ]] || { error "No existe $COMPOSE_FILE (instala primero el stack)."; return 1; }
  docker compose --project-name erpnext -f "$COMPOSE_FILE" ps | grep -q backend || {
    error "El stack no está corriendo. Levántalo antes."; return 1; }
  local DB_PASSWORD ADMIN_PASSWORD SITE_NAME2
  DB_PASSWORD=$(grep '^DB_PASSWORD=' "$ENV_FILE" | cut -d= -f2-)
  read -rp "    🌐 Dominio del segundo sitio (ej: energy.maesred.com): " SITE_NAME2
  [[ -z "$SITE_NAME2" ]] && { error "Dominio obligatorio."; return 1; }
  read -s -rp "    🔒 Contraseña Administrator (nueva o la del backup): " ADMIN_PASSWORD; echo ""
  # ─── Apps del segundo sitio ───
  local INSTALL_ERPNEXT2 INSTALL_MAESRED2
  read -rp "    📦 ¿Instalar ERPNext? [Y/n]: " INSTALL_ERPNEXT2
  read -rp "    ⚡ ¿Instalar Maesred Energy? [y/N]: " INSTALL_MAESRED2
  INSTALL_ERPNEXT2=$(echo "${INSTALL_ERPNEXT2:-y}" | tr '[:upper:]' '[:lower:]')
  INSTALL_MAESRED2=$(echo "${INSTALL_MAESRED2:-n}" | tr '[:upper:]' '[:lower:]')
  local FLAGS2=""
  [[ "$INSTALL_ERPNEXT2" == "y" ]] && FLAGS2="$FLAGS2 --install-app erpnext"
  [[ "$INSTALL_MAESRED2" == "y" ]] && FLAGS2="$FLAGS2 --install-app maesred_energy"
  # ─── ¿Restaurar? ───
  local BACKUP_DIR2="${PLATFORM_DIR}/backups/6_segundo_sitio"
  mkdir -p "$BACKUP_DIR2"
  info "Carpeta de backups: ${BACKUP_DIR2}"
  local RESTORE2="n" DB2="" PUB2="" PRIV2=""
  read -rp "    ♻️  ¿Restaurar backup? [y/N]: " RESTORE2
  RESTORE2=$(echo "${RESTORE2:-n}" | tr '[:upper:]' '[:lower:]')
  if [[ "$RESTORE2" == "y" ]]; then
    ls -1 "$BACKUP_DIR2" 2>/dev/null | sed 's/^/         /'
    DB2=$(ls -1t "$BACKUP_DIR2"/*database*.sql.gz 2>/dev/null | head -1)
    PUB2=$(ls -1t "$BACKUP_DIR2"/*-files.tar 2>/dev/null | grep -v private | head -1)
    PRIV2=$(ls -1t "$BACKUP_DIR2"/*private-files.tar 2>/dev/null | head -1)
    [[ -f "$DB2" ]] || { error "No hay *database*.sql.gz en ${BACKUP_DIR2}"; return 1; }
    info "Usaré: ${DB2##*/} ${PUB2:+(+públicos)} ${PRIV2:+(+privados)}"
  fi
  # ─── Crear sitio ───
  section_header "🏗️  CREANDO ${SITE_NAME2}"
  if ! docker compose --project-name erpnext -f "$COMPOSE_FILE" exec -T backend \
      bench new-site --mariadb-user-host-login-scope=% \
        --db-root-username root --db-root-password "$DB_PASSWORD" --db-host db \
        $FLAGS2 --admin-password "$ADMIN_PASSWORD" "$SITE_NAME2"; then
    error "Falló la creación de ${SITE_NAME2}."; return 1
  fi
  success "Sitio ${SITE_NAME2} creado."
  # ─── Restaurar ───
  if [[ "$RESTORE2" == "y" ]]; then
    section_header "♻️  RESTAURANDO EN ${SITE_NAME2}"
    local CID C_BAK RARGS=()
    CID=$(docker compose --project-name erpnext -f "$COMPOSE_FILE" ps -q backend)
    C_BAK="/home/frappe/frappe-bench/sites/${SITE_NAME2}/private/backups"
    docker compose --project-name erpnext -f "$COMPOSE_FILE" exec -T backend mkdir -p "$C_BAK"
    docker cp "$DB2" "${CID}:${C_BAK}/$(basename "$DB2")"
    [[ -f "$PUB2" ]]  && docker cp "$PUB2"  "${CID}:${C_BAK}/$(basename "$PUB2")"
    [[ -f "$PRIV2" ]] && docker cp "$PRIV2" "${CID}:${C_BAK}/$(basename "$PRIV2")"
    [[ -f "$PUB2" ]]  && RARGS+=(--with-public-files  "${C_BAK}/$(basename "$PUB2")")
    [[ -f "$PRIV2" ]] && RARGS+=(--with-private-files "${C_BAK}/$(basename "$PRIV2")")
    docker compose --project-name erpnext -f "$COMPOSE_FILE" exec -T backend \
      bench --site "$SITE_NAME2" restore "${C_BAK}/$(basename "$DB2")" "${RARGS[@]}" || {
        error "Falló la restauración."; return 1; }

    # encryption_key + claves propias desde el site_config_backup (NO van en la BD)
    local CFG2 EKEY2 NKEY2
    CFG2=$(ls -1t "$BACKUP_DIR2"/*site_config_backup.json 2>/dev/null | head -1)
    if [[ -f "$CFG2" ]]; then
      EKEY2=$(python3 -c "import json,sys;print(json.load(open(sys.argv[1])).get('encryption_key',''))" "$CFG2")
      NKEY2=$(python3 -c "import json,sys;print(json.load(open(sys.argv[1])).get('maesred_node_red_api_key',''))" "$CFG2")
      [[ -n "$EKEY2" ]] && docker compose --project-name erpnext -f "$COMPOSE_FILE" exec -T backend \
        bench --site "$SITE_NAME2" set-config encryption_key "$EKEY2"
      [[ -n "$NKEY2" ]] && docker compose --project-name erpnext -f "$COMPOSE_FILE" exec -T backend \
        bench --site "$SITE_NAME2" set-config maesred_node_red_api_key "$NKEY2"
      success "Claves del backup aplicadas (encryption_key${NKEY2:+ + node_red})."
    fi

    docker compose --project-name erpnext -f "$COMPOSE_FILE" exec -T backend \
      bench --site "$SITE_NAME2" migrate || warning "migrate con warnings."

    docker compose --project-name erpnext -f "$COMPOSE_FILE" exec -T backend \
      bench --site "$SITE_NAME2" clear-cache || true

    success "Restaurado ✅ (contraseña de Administrator = la del backup)"
  fi
  # ─── Config final ───
  docker compose --project-name erpnext -f "$COMPOSE_FILE" exec -T backend \
    bench --site "$SITE_NAME2" set-config developer_mode 0
  docker compose --project-name erpnext -f "$COMPOSE_FILE" exec -T backend \
    bench --site "$SITE_NAME2" clear-cache
  info "Scheduler: $(docker compose --project-name erpnext -f "$COMPOSE_FILE" exec -T backend bench --site "$SITE_NAME2" scheduler status 2>&1 | tail -1)"
  # ─── Worker MQTT para este sitio (opcional) ───
  if [[ "$INSTALL_MAESRED2" == "y" ]]; then
    local SLUG WORKER="${GITOPS_DIR}/compose.worker-$(echo "$SITE_NAME2" | tr '.' '-').yaml"
    read -rp "    🤖 ¿Añadir un worker MQTT para ${SITE_NAME2}? [Y/n]: " W2
    W2=$(echo "${W2:-y}" | tr '[:upper:]' '[:lower:]')
    if [[ "$W2" == "y" ]]; then
      cat > "$WORKER" <<EOF2
services:
  mqtt-worker-$(echo "$SITE_NAME2" | tr '.' '-'):
    image: \${CUSTOM_IMAGE}:\${CUSTOM_TAG}
    container_name: maesred-mqtt-worker-$(echo "$SITE_NAME2" | tr '.' '-')
    env_file: [${ENV_FILE}]
    volumes:
      - sites:/home/frappe/frappe-bench/sites
      - sites-assets:/home/frappe/frappe-bench/assets
      - apps:/home/frappe/frappe-bench/apps
    working_dir: /home/frappe/frappe-bench/sites
    entrypoint: ["/home/frappe/frappe-bench/env/bin/python", "-m", "frappe.utils.bench_helper"]
    command: ["frappe", "--site", "${SITE_NAME2}", "execute", "frappe.get_attr('maesred_energy.scripts.mqtt_worker.run')()"]
    restart: unless-stopped
    stop_signal: SIGTERM
    stop_grace_period: 30s
    networks: [erpnext_default]
volumes:
  sites:
  sites-assets:
  apps:
networks:
  erpnext_default:
    external: true
EOF2
      docker compose --project-name erpnext --env-file "$ENV_FILE" \
        -f "$COMPOSE_FILE" -f "$WORKER" up -d || warning "No se pudo levantar el worker del 2º sitio."
      info "Worker: maesred-mqtt-worker-$(echo "$SITE_NAME2" | tr '.' '-')"
    fi
  fi
  success "Segundo sitio listo: ${SITE_NAME2}"
  info "Añade el dominio al túnel/nginx y pruébalo con: curl -I https://${SITE_NAME2}/"
}