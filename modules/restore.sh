#!/usr/bin/env bash
# =============================================================================
# VERSION 2
# MÓDULO: Restauración de ERPNext 16 Suite (Versión Definitiva Anti-Huérfanos)
# - Multi-sitio
# - Validación de contraseña MariaDB
# - Instalación automática de apps faltantes (builder, blog, etc.)
# - Logs detallados
# =============================================================================
module_restore() {
  set +e
  set +u
  set +o pipefail
  export MSYS_NO_PATHCONV=1
  export MSYS2_ARG_CONV_EXCL="*"

  # ─── Rutas de la plataforma ───
  local PLATFORM_DIR="${PLATFORM_DIR:-/home/maesred/plataforma/frappe}"
  local GITOPS_DIR="${GITOPS_DIR:-${PLATFORM_DIR}/gitops}"
  local BACKUPS_DIR="${BACKUPS_DIR:-${PLATFORM_DIR}/backups}"
  local LOGS_DIR="${LOGS_DIR:-${PLATFORM_DIR}/logs}"
  local BACKUP_BASE_DIR="${BACKUP_BASE_DIR:-$BACKUPS_DIR}"
  local PROJECT_NAME="erpnext"
  local LOG_FILE="$LOGS_DIR/restore_$(date +%Y%m%d_%H%M%S).log"

  mkdir -p "$BACKUP_BASE_DIR" "$LOGS_DIR" 2>/dev/null || true
  info "📝 Log de restauración: $LOG_FILE"
  exec > >(tee -a "$LOG_FILE") 2>&1

  _docker_bash() {
    MSYS_NO_PATHCONV=1 MSYS2_ARG_CONV_EXCL="*" \
      docker compose --project-name "$PROJECT_NAME" exec -T backend bash -c "$1"
  }
  _docker_db() {
    MSYS_NO_PATHCONV=1 MSYS2_ARG_CONV_EXCL="*" \
      docker compose --project-name "$PROJECT_NAME" exec -T db bash -c "$1"
  }

  # ─── Función CRÍTICA: Registrar app en Python + apps.txt + sitio ───
  _full_register_app() {
    local app_name="$1"
    local site_name="$2"
    info "  🔧 Registrando '$app_name' completamente..."

    info "    📦 pip install -e (entorno virtual)..."
    local pip_output pip_status=0
    pip_output=$(_docker_bash "cd /home/frappe/frappe-bench && env/bin/pip install -e apps/$app_name 2>&1") || pip_status=$?
    if [[ $pip_status -ne 0 ]]; then
      warning "    ⚠️  pip falló:"
      echo "$pip_output" | tail -3
    else
      success "    ✅ Python puede importar '$app_name'"
    fi

    info "    📝 apps.txt (global)..."
    _docker_bash "grep -q '^$app_name\$' /home/frappe/frappe-bench/sites/apps.txt || echo '$app_name' >> /home/frappe/frappe-bench/sites/apps.txt"

    info "    📝 apps.txt (sitio)..."
    _docker_bash "grep -q '^$app_name\$' /home/frappe/frappe-bench/sites/$site_name/apps.txt || echo '$app_name' >> /home/frappe/frappe-bench/sites/$site_name/apps.txt"

    info "    🔨 bench install-app..."
    local install_output install_status=0
    install_output=$(_docker_bash "bench --site '$site_name' install-app '$app_name' 2>&1") || install_status=$?
    if echo "$install_output" | grep -qiE "success|installed|already|done"; then
      success "    ✅ '$app_name' instalada en el sitio."
      return 0
    elif echo "$install_output" | grep -qiE "error|failed|traceback"; then
      warning "    ⚠️  install-app reportó:"
      echo "$install_output" | tail -5
      return 1
    fi
    return 0
  }

  # =========================================================================
  # PASO 0: Validar contraseña MariaDB (ANTES de tocar nada)
  # =========================================================================
  section_header "🔐 VALIDACIÓN DE CREDENCIALES"

  local db_pass=""
  [[ -f "$GITOPS_DIR/erpnext.env" ]] && db_pass=$(grep "^DB_PASSWORD=" "$GITOPS_DIR/erpnext.env" | cut -d '=' -f2)

  if [[ -z "$db_pass" ]]; then
    read -s -rp "    🔒 Contraseña root MariaDB (del entorno actual): " db_pass
    echo ""
  fi

  info "Verificando que la contraseña funcione contra el contenedor 'db'..."
  if ! docker compose --project-name "$PROJECT_NAME" exec -T db \
    mariadb -u root -p"$db_pass" -e "SELECT 1" >/dev/null 2>&1; then
    error "❌ La contraseña de root NO funciona contra el contenedor 'db'."
    error "💡 Verifica el valor de DB_PASSWORD en: $GITOPS_DIR/erpnext.env"
    error "💡 O edítalo manualmente si el contenedor tiene otra contraseña."
    set -e; set -u; set -o pipefail
    return 1
  fi
  success "✅ Contraseña de MariaDB verificada."

  # =========================================================================
  # PASO 1: Verificar contenedores y listar backups
  # =========================================================================
  section_header "🔄 RESTAURACIÓN DE ERPNext 16 Suite"

  if ! docker compose --project-name "$PROJECT_NAME" ps 2>/dev/null | grep -q "Up"; then
    error "Contenedores no están corriendo."
    set -e; set -u; set -o pipefail
    return 1
  fi
  success "Contenedores activos."

  if [[ ! -d "$BACKUP_BASE_DIR" ]] || [[ -z "$(ls -A "$BACKUP_BASE_DIR" 2>/dev/null)" ]]; then
    error "No se encontraron backups en $BACKUP_BASE_DIR"
    set -e; set -u; set -o pipefail
    return 1
  fi

  info "Backups disponibles en: $BACKUP_BASE_DIR"
  echo ""
  local backups=()
  local i=1
  for dir in "$BACKUP_BASE_DIR"/*/; do
    [[ -d "$dir" ]] || continue
    local dirname size
    dirname=$(basename "$dir")
    [[ "$dirname" == restore_temp_* ]] && continue
    size=$(du -sh "$dir" 2>/dev/null | cut -f1)
    printf "       [%d] %s  (%s)\n" "$i" "$dirname" "$size"
    backups+=("$dirname")
    ((i++))
  done
  echo "       [0] Cancelar"
  echo ""

  local selection
  read -rp "    👉 Selecciona el número del backup: " selection
  [[ "$selection" == "0" ]] && { warning "Cancelado."; set -e; set -u; set -o pipefail; return 0; }
  if ! [[ "$selection" =~ ^[0-9]+$ ]] || [[ "$selection" -lt 1 ]] || [[ "$selection" -gt "${#backups[@]}" ]]; then
    error "Selección inválida."
    set -e; set -u; set -o pipefail
    return 1
  fi
  local selected_backup="${backups[$((selection-1))]}"
  local backup_dir="$BACKUP_BASE_DIR/$selected_backup"
  success "Backup: $selected_backup"

  # =========================================================================
  # PASO 2: Detectar sitio destino
  # =========================================================================
  section_header "🔍 DETECCIÓN DE SITIO DESTINO"

  local active_site
  active_site=$(get_active_site 2>/dev/null || echo "")

  local sites
  sites=$(_docker_bash "ls /home/frappe/frappe-bench/sites/ 2>/dev/null | grep -vE '^(assets|apps\.json|apps\.txt|common_site_config\.json|\.build|archived)$' || true" | tr -d '\r')

  local target_site
  if [[ -z "$sites" ]]; then
    target_site="localhost"
  else
    echo ""
    info "Sitios detectados:"
    local site_array=()
    local j=1
    local default_choice=""
    while IFS= read -r site; do
      [[ -z "$site" ]] && continue
      if [[ "$site" == "$active_site" ]]; then
        printf "       [%d] %s  ⭐ (activo)\n" "$j" "$site"
        default_choice="$j"
      else
        printf "       [%d] %s\n" "$j" "$site"
      fi
      site_array+=("$site")
      ((j++))
    done <<< "$sites"
    printf "       [%d] Crear nuevo sitio 'localhost'\n" "$j"
    echo "       [0] Otro nombre"
    echo ""

    local prompt="    👉 Selecciona"
    [[ -n "$default_choice" ]] && prompt="$prompt [Enter = $default_choice]"
    prompt="$prompt: "
    local site_selection
    read -rp "$prompt" site_selection

    if [[ -z "$site_selection" && -n "$default_choice" ]]; then
      site_selection="$default_choice"
    fi

    if [[ "$site_selection" == "0" ]]; then
      read -rp "    🌐 Nombre: " target_site
    elif [[ "$site_selection" == "$j" ]]; then
      target_site="localhost"
    else
      target_site="${site_array[$((site_selection-1))]}"
    fi
  fi
  info "Sitio destino: $target_site"

  # =========================================================================
  # PASO 3: Análisis de archivos del backup
  # =========================================================================
  section_header "📄 ANÁLISIS DE ARCHIVOS"

  local db_files sample_file backup_timestamp source_site needs_rename=false
  db_files=$(find "$backup_dir" -maxdepth 1 -name "*-database.sql.gz" 2>/dev/null)
  if [[ -z "$db_files" ]]; then
    error "No se encontró archivo de base de datos en $backup_dir"
    set -e; set -u; set -o pipefail
    return 1
  fi
  sample_file=$(basename "$db_files" | head -n 1)
  backup_timestamp=$(echo "$sample_file" | grep -oE '^[0-9]{8}_[0-9]{6}')
  source_site=$(echo "$sample_file" | sed "s/^${backup_timestamp}-//; s/-database.sql.gz$//")
  info "Sitio origen: $source_site"
  info "Sitio destino: $target_site"
  [[ "$source_site" != "$target_site" ]] && needs_rename=true

  # =========================================================================
  # PASO 4: Preparar archivos (renombrar si es necesario)
  # =========================================================================
  section_header "🛠️  PREPARANDO ARCHIVOS"

  local work_dir="$LOGS_DIR/restore_temp_$(date +%s)"
  mkdir -p "$work_dir"
  trap 'rm -rf "$work_dir" 2>/dev/null' EXIT

  for file in "$backup_dir"/*; do
    local filename newname
    filename=$(basename "$file")
    [[ -d "$file" ]] && continue
    [[ "$filename" == sites_volume_backup_* ]] && continue
    [[ "$filename" == mariadb_full_dump_* ]] && continue
    [[ "$filename" == erpnext.env ]] && continue
    [[ "$filename" == erpnext.yaml ]] && continue
    [[ "$filename" == MANIFEST.txt ]] && continue
    if [[ "$needs_rename" == true ]] && [[ "$filename" == *"$source_site"* ]]; then
      newname=$(echo "$filename" | sed "s/$source_site/$target_site/g")
      cp "$file" "$work_dir/$newname"
      info "  $filename → $newname"
    else
      cp "$file" "$work_dir/$filename"
    fi
  done
  success "Archivos preparados."

  # =========================================================================
  # PASO 5: Verificar/eliminar sitio destino si existe
  # =========================================================================
  section_header "🔍 VERIFICANDO SITIO DESTINO"

  local site_dir_exists db_exists
  site_dir_exists=$(_docker_bash "test -d /home/frappe/frappe-bench/sites/$target_site && echo yes || echo no" | tr -d '\r')
  db_exists=$(_docker_db "mariadb -u root -p'$db_pass' -e \"SHOW DATABASES LIKE '$target_site';\" 2>/dev/null | grep -c '$target_site' || echo 0" | tr -d '\r')

  if [[ "$site_dir_exists" == "yes" ]] || [[ "$db_exists" != "0" ]]; then
    warning "El sitio '$target_site' YA EXISTE (dir: $site_dir_exists, db: $db_exists)"
    if ! confirm "¿Eliminar sitio existente y restaurar"; then
      warning "Cancelado."
      set -e; set -u; set -o pipefail
      return 0
    fi
    warning "Eliminando sitio: $target_site"
    _docker_bash "chmod -R 777 /home/frappe/frappe-bench/sites/$target_site/private/backups/ 2>/dev/null || true"
    _docker_bash "bench drop-site $target_site --root-password '$db_pass' --force --no-backup 2>&1 | tail -5 || true"
    _docker_db "mariadb -u root -p'$db_pass' -e \"DROP DATABASE IF EXISTS \\\`$target_site\\\`; DROP USER IF EXISTS '$target_site'@'%';\" 2>/dev/null || true"
    _docker_bash "rm -rf /home/frappe/frappe-bench/sites/$target_site 2>/dev/null || true"
    _docker_bash "rm -rf /home/frappe/frappe-bench/sites/archived/$target_site 2>/dev/null || true"
    success "Sitio eliminado."
  fi

  # =========================================================================
  # PASO 6: Crear sitio vacío
  # =========================================================================
  section_header "🏗️  CREANDO SITIO VACÍO"

  info "Creando sitio: $target_site"
  local new_site_output
  new_site_output=$(_docker_bash "bench new-site \
    --mariadb-user-host-login-scope=% \
    --db-root-username root \
    --db-root-password '$db_pass' \
    --db-host db \
    --admin-password '$db_pass' \
    --force \
    '$target_site' 2>&1" || true)

  if echo "$new_site_output" | grep -qi "error\|failed\|access denied"; then
    error "No se pudo crear el sitio:"
    echo "$new_site_output"
    set -e; set -u; set -o pipefail
    return 1
  fi
  success "Sitio '$target_site' creado."

  # =========================================================================
  # PASO 7: Activar developer_mode
  # =========================================================================
  section_header "⚙️  ACTIVANDO MODO DESARROLLADOR"
  sleep 5
  _docker_bash "bench --site '$target_site' set-config developer_mode 1 || true"
  _docker_bash "bench --site '$target_site' clear-cache || true"
  success "developer_mode activado."

  # =========================================================================
  # PASO 8: Restaurar apps custom (si el backup las incluye)
  # =========================================================================
  section_header "📦 PASO 1/4: RESTAURANDO APPS PERSONALIZADAS"
  local custom_apps_backup
  custom_apps_backup=$(find "$backup_dir" -name "custom_apps_*.tar.gz" 2>/dev/null | head -n 1)
  local custom_apps_list=""

  if [[ -n "$custom_apps_backup" ]]; then
    info "Backup de apps encontrado: $(basename "$custom_apps_backup")"
    if confirm "¿Restaurar apps personalizadas"; then
      local tar_custom_win_path="$custom_apps_backup"
      command -v cygpath &>/dev/null && tar_custom_win_path=$(cygpath -w "$custom_apps_backup" 2>/dev/null || echo "$custom_apps_backup")

      info "Transfiriendo al contenedor..."
      MSYS_NO_PATHCONV=1 MSYS2_ARG_CONV_EXCL="*" \
        docker compose --project-name "$PROJECT_NAME" cp "$tar_custom_win_path" "backend:/home/frappe/custom_apps.tar.gz"

      info "Extrayendo..."
      _docker_bash "cd /home/frappe/frappe-bench/apps && tar xzf /home/frappe/custom_apps.tar.gz && rm /home/frappe/custom_apps.tar.gz"
      success "Apps extraídas."

      local restored_apps
      restored_apps=$(_docker_bash "ls -d /home/frappe/frappe-bench/apps/*/ 2>/dev/null | xargs -n1 basename | grep -vE '^(frappe|erpnext|hrms|crm|print_designer|builder|blog|payments|maesred_energy|lab17025)$' | tr -d '\r'" || echo "")

      for app in $restored_apps; do
        echo ""
        info "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
        info "Procesando: $app"
        info "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
        _full_register_app "$app" "$target_site"
        custom_apps_list="$custom_apps_list $app"
      done
      success "Apps custom registradas e instaladas."
    fi
  else
    info "No hay backup de apps personalizadas."
  fi

  # =========================================================================
  # PASO 9: Copiar archivos de backup al contenedor
  # =========================================================================
  section_header "📤 PASO 2/4: COPIANDO ARCHIVOS DE BACKUP"
  _docker_bash "mkdir -p /home/frappe/frappe-bench/sites/$target_site/private/backups/"

  local tar_file="$LOGS_DIR/restore_$(date +%s).tar"
  tar -cf "$tar_file" -C "$work_dir" .

  local tar_win_path="$tar_file"
  command -v cygpath &>/dev/null && tar_win_path=$(cygpath -w "$tar_file" 2>/dev/null || echo "$tar_file")

  MSYS_NO_PATHCONV=1 MSYS2_ARG_CONV_EXCL="*" \
    docker compose --project-name "$PROJECT_NAME" cp "$tar_win_path" "backend:/home/frappe/restore.tar"

  _docker_bash "tar -xf /home/frappe/restore.tar -C /home/frappe/frappe-bench/sites/$target_site/private/backups/ && rm /home/frappe/restore.tar"
  rm -f "$tar_file"
  success "Archivos listos."

  # =========================================================================
  # PASO 10: Restaurar base de datos
  # =========================================================================
  section_header "🚀 PASO 3/4: RESTAURANDO BASE DE DATOS"
  local db_file db_filename
  db_file=$(find "$work_dir" -name "*-database.sql.gz" | head -n 1)
  db_filename=$(basename "$db_file")
  [[ -z "$db_file" ]] && { error "No hay archivo de BD."; set -e; set -u; set -o pipefail; return 1; }

  read -rp "    📎 ¿Restaurar archivos adjuntos? [y/N]: " restore_files_input
  local restore_files
  restore_files=$(echo "${restore_files_input:-n}" | tr '[:upper:]' '[:lower:]')

  local restore_cmd
  if [[ "$restore_files" == "y" ]]; then
    restore_cmd="bench --site $target_site restore \
      --db-root-username root \
      --db-root-password '$db_pass' \
      --with-public-files /home/frappe/frappe-bench/sites/$target_site/private/backups/${backup_timestamp}-${target_site}-files.tar \
      --with-private-files /home/frappe/frappe-bench/sites/$target_site/private/backups/${backup_timestamp}-${target_site}-private-files.tar \
      /home/frappe/frappe-bench/sites/$target_site/private/backups/$db_filename"
  else
    restore_cmd="bench --site $target_site restore \
      --db-root-username root \
      --db-root-password '$db_pass' \
      /home/frappe/frappe-bench/sites/$target_site/private/backups/$db_filename"
  fi

  info "Ejecutando restore..."
  _docker_bash "$restore_cmd"
  success "Base de datos restaurada."

  # =========================================================================
  # PASO 11: Regenerar DocTypes + migrate
  # =========================================================================
  section_header "🔧 PASO 4/4: GENERANDO ARCHIVOS DE DOCTYPES Y MIGRATE"

  _docker_bash "bench --site '$target_site' set-config developer_mode 1 || true"
  _docker_bash "bench --site '$target_site' clear-cache || true"

  if [[ -n "$custom_apps_list" ]]; then
    info "Generando archivos .json y .py para DocTypes custom..."

    local py_sync_script="$LOGS_DIR/sync_doctypes_$$.py"
    cat > "$py_sync_script" << 'PYEOF'
import frappe
import json
import os

doctypes = frappe.get_all('DocType', filters={
    'module': ['in', ['Maesred', 'Lab 17025']]
}, fields=['name', 'module'])

print(f'Encontrados {len(doctypes)} DocTypes custom para sincronizar.')

for dt in doctypes:
    try:
        doc = frappe.get_doc('DocType', dt.name)
        if 'Maesred' in dt.module:
            app_name = 'maesred_energy'
            module_name = 'maesred'
        elif 'Lab 17025' in dt.module:
            app_name = 'lab17025'
            module_name = 'lab_17025'
        else:
            continue

        app_path = f'/home/frappe/frappe-bench/apps/{app_name}/{app_name}'
        doctype_snake = dt.name.lower().replace(' ', '_').replace('-', '_')
        class_name = dt.name.replace(' ', '').replace('-', '')

        doctype_path = f'{app_path}/{module_name}/doctype/{doctype_snake}'
        os.makedirs(doctype_path, exist_ok=True)

        for p in [f'{app_path}/__init__.py', f'{app_path}/{module_name}/__init__.py', f'{doctype_path}/__init__.py']:
            if not os.path.exists(p):
                with open(p, 'w') as f:
                    f.write('')

        json_data = doc.as_dict()
        # ⚠️ CONSERVAR 'name' y 'doctype' — Frappe los necesita para sync
        for key in ['owner', 'creation', 'modified', 'modified_by']:
            json_data.pop(key, None)

        with open(f'{doctype_path}/{doctype_snake}.json', 'w') as f:
            json.dump(json_data, f, indent=1, default=str, ensure_ascii=False)

        py_file = f'{doctype_path}/{doctype_snake}.py'
        with open(py_file, 'w') as f:
            f.write(
                f'import frappe\n'
                f'from frappe.model.document import Document\n\n\n'
                f'class {class_name}(Document):\n'
                f'\tpass\n'
            )

        print(f'  ✅ Sincronizado: {dt.name}')
    except Exception as e:
        print(f'  ⚠️  Error sincronizando {dt.name}: {e}')

frappe.db.commit()
print('✅ Sincronización de DocTypes custom completada.')
PYEOF

    local py_win_path="$py_sync_script"
    command -v cygpath &>/dev/null && py_win_path=$(cygpath -w "$py_sync_script" 2>/dev/null || echo "$py_sync_script")

    MSYS_NO_PATHCONV=1 MSYS2_ARG_CONV_EXCL="*" \
      docker compose --project-name "$PROJECT_NAME" cp "$py_win_path" "backend:/tmp/sync_doctypes.py"

    _docker_bash "bench --site '$target_site' console < /tmp/sync_doctypes.py"

    rm -f "$py_sync_script"
    _docker_bash "rm -f /tmp/sync_doctypes.py"
    success "Archivos .json y .py generados."
  fi

  if [[ -n "$custom_apps_list" ]]; then
    info "Re-registrando apps custom..."
    for app in $custom_apps_list; do
      _full_register_app "$app" "$target_site"
    done
  fi

  info "Ejecutando migrate..."
  set +eu
  local migrate_output migrate_status=0
  migrate_output=$(_docker_bash "bench --site '$target_site' migrate 2>&1") || migrate_status=$?
  echo "$migrate_output"
  set -eu

  if echo "$migrate_output" | grep -qi "orphan"; then
    warning "⚠️  Se detectaron DocTypes huérfanos durante el migrate."
  else
    success "✅ Migrate completado."
  fi

  # =========================================================================
  # PASO 12: Detectar e instalar apps disponibles pero faltantes
  # =========================================================================
  section_header "🧩 VERIFICANDO APPS FALTANTES"

  # Apps base de la imagen: no se tratan como apps custom al restaurar.
  local BASE_APPS=" frappe erpnext crm hrms print_designer builder blog payments lab17025 maesred_energy "

  # Apps disponibles en el contenedor
  local available_apps
  available_apps=$(_docker_bash "ls -d /home/frappe/frappe-bench/apps/*/ 2>/dev/null | xargs -n1 basename | tr -d '\r' | sort" || echo "")

  # Apps instaladas en el sitio
  local installed_apps
  installed_apps=$(_docker_bash "bench --site '$target_site' list-apps 2>/dev/null | tr -d '\r' | sort" || echo "")

  # Apps faltantes = disponibles - instaladas
  local missing_apps=""
  for app in $available_apps; do
    if ! echo "$installed_apps" | grep -q "^${app}$"; then
      missing_apps="$missing_apps $app"
    fi
  done
  missing_apps=$(echo "$missing_apps" | xargs 2>/dev/null || echo "")

  if [[ -z "$missing_apps" ]]; then
    success "✅ Todas las apps disponibles ya están instaladas en el sitio."
  else
    echo ""
    warning "⚠️  Apps disponibles en el contenedor pero NO instaladas en el sitio:"
    for app in $missing_apps; do
      colorize "yellow" "       ➤ $app"
    done
    echo ""

    # Apps "sugeridas" (las que típicamente se quieren instalar sin preguntar)
    local suggested_apps="builder blog"
    local auto_install_list=""

    for app in $missing_apps; do
      for sug in $suggested_apps; do
        if [[ "$app" == "$sug" ]]; then
          auto_install_list="$auto_install_list $app"
        fi
      done
    done
    auto_install_list=$(echo "$auto_install_list" | xargs 2>/dev/null || echo "")

    if [[ -n "$auto_install_list" ]]; then
      echo ""
      info "Apps sugeridas para instalar automáticamente:"
      for app in $auto_install_list; do
        info "       ✓ $app"
      done
      echo ""

      if confirm "¿Instalar estas apps ahora"; then
        for app in $auto_install_list; do
          echo ""
          info "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
          info "Instalando: $app"
          info "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
          _full_register_app "$app" "$target_site"
        done

        info "Recompilando assets (puede tardar)..."
        _docker_bash "bench build" || warning "bench build tuvo warnings."
        success "Apps instaladas y assets compilados."
      else
        info "Instalación omitida. Puedes instalarlas después con:"
        for app in $auto_install_list; do
          echo "       docker compose -p $PROJECT_NAME exec backend bench --site $target_site install-app $app"
        done
      fi
    fi

    # Apps no sugeridas: solo informar
    local other_missing=""
    for app in $missing_apps; do
      if ! echo "$auto_install_list" | grep -q "$app"; then
        other_missing="$other_missing $app"
      fi
    done
    other_missing=$(echo "$other_missing" | xargs 2>/dev/null || echo "")

    if [[ -n "$other_missing" ]]; then
      echo ""
      info "Otras apps disponibles (no instaladas):"
      for app in $other_missing; do
        info "       • $app"
      done
      info "💡 Puedes instalarlas manualmente si las necesitas."
    fi
  fi

  # =========================================================================
  # PASO 13: Limpieza final
  # =========================================================================
  info "Limpiando caché..."
  _docker_bash "bench --site '$target_site' clear-cache 2>/dev/null || true"
  _docker_bash "bench --site '$target_site' clear-website-cache 2>/dev/null || true"
  info "Habilitando scheduler..."
  _docker_bash "bench --site '$target_site' enable-scheduler 2>/dev/null || true"

  if [[ -n "${work_dir:-}" && -d "$work_dir" ]]; then
    rm -rf "$work_dir"
  fi
  trap - EXIT
  _docker_bash "rm -rf /home/frappe/frappe-bench/sites/$target_site/private/backups/ 2>/dev/null || true"

  # =========================================================================
  # PASO 14: Verificación final
  # =========================================================================
  section_header "🔎 VERIFICACIÓN FINAL"

  info "Apps instaladas en el sitio:"
  _docker_bash "bench --site '$target_site' list-apps"

  info ""
  info "DocTypes custom en la BD:"
  local verify_script="$LOGS_DIR/verify_doctypes_$$.py"
  cat > "$verify_script" <<'PYEOF'
import frappe

for label, filters in (
    ('Maesred', {'module': ['like', '%Maesred%']}),
    ('Lab 17025', {'module': 'Lab 17025'}),
):
    doctypes = frappe.get_all('DocType', filters=filters, fields=['name'])
    print(f'  DocTypes {label}:')
    for d in doctypes:
        print(f'    ✅ {d.name}')
    if not doctypes:
        print(f'    ❌ No se encontraron DocTypes de {label}')
PYEOF

  local verify_win_path="$verify_script"
  command -v cygpath &>/dev/null && verify_win_path=$(cygpath -w "$verify_script" 2>/dev/null || echo "$verify_script")

  MSYS_NO_PATHCONV=1 MSYS2_ARG_CONV_EXCL="*" \
    docker compose --project-name "$PROJECT_NAME" cp "$verify_win_path" "backend:/tmp/verify_doctypes.py"

  _docker_bash "bench --site '$target_site' console < /tmp/verify_doctypes.py" 2>&1 | grep -E "✅|❌" || echo "  (verificación manual requerida)"

  rm -f "$verify_script"
  _docker_bash "rm -f /tmp/verify_doctypes.py"

  # ⭐ Registrar sitio activo
  if set_active_site "$target_site"; then
    success "Sitio activo actualizado: $target_site"
  fi

  # =========================================================================
  # Resumen
  # =========================================================================
  section_header "🎉 RESTAURACIÓN COMPLETADA"
  echo ""
  colorize "green" "    ╔═══════════════════════════════════════════════════════════╗"
  colorize "green" "    ║  ✅ Sitio restaurado exitosamente                         ║"
  colorize "green" "    ╠═══════════════════════════════════════════════════════════╣"
  colorize "green" "    ║  🌐 Sitio: $target_site"
  colorize "green" "    ║  👤 Usuario: Administrator"
  colorize "green" "    ║  🔑 Contraseña: $db_pass"
  colorize "green" "    ║  📝 Log: $LOG_FILE"
  colorize "green" "    ╚═══════════════════════════════════════════════════════════╝"
  echo ""

  set -e
  set -u
  set -o pipefail

  echo ""
  read -rp "    Presiona ENTER para volver al menú principal..."
}