#!/usr/bin/env bash
# =============================================================================
# MÓDULO: Eliminar App Frappe (Desinstalación Segura)
# =============================================================================
module_delete_app() {
  section_header "🗑️  ELIMINAR APP FRAPPE"

  # ─── Rutas de la plataforma ───
  local PLATFORM_DIR="${PLATFORM_DIR:-/home/maesred/plataforma/frappe}"
  local GITOPS_DIR="${GITOPS_DIR:-${PLATFORM_DIR}/gitops}"
  local APPS_DIR="${APPS_DIR:-${PLATFORM_DIR}/apps}"
  local PROJECT_NAME="erpnext"
  local APPS_HOST_DIR="$APPS_DIR"

  # ─── Verificar contenedores ───
  if ! docker compose --project-name "$PROJECT_NAME" ps 2>/dev/null | grep -q "Up"; then
    error "Los contenedores de ERPNext no están corriendo."
    return 1
  fi

  # ─── Detectar sitio activo ───
  local active_site
  active_site=$(get_active_site 2>/dev/null || echo "")

  local sites_list
  sites_list=$(docker compose --project-name "$PROJECT_NAME" exec -T backend bash -c \
    "find /home/frappe/frappe-bench/sites/ -mindepth 1 -maxdepth 1 -type d -exec basename {} \; | grep -v '^assets$'" | tr -d '\r')

  if [[ -z "$sites_list" ]]; then
    error "No hay sitios disponibles."
    return 1
  fi

  local site_array=()
  local j=1
  local default_choice=""
  echo ""
  info "Sitios disponibles:"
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
  done <<< "$sites_list"
  echo ""

  local prompt="    👉 Selecciona el sitio"
  [[ -n "$default_choice" ]] && prompt="$prompt [Enter = $default_choice]"
  prompt="$prompt: "
  local site_choice
  read -rp "$prompt" site_choice

  if [[ -z "$site_choice" && -n "$default_choice" ]]; then
    site_choice="$default_choice"
  fi

  if ! [[ "$site_choice" =~ ^[0-9]+$ ]] || [[ "$site_choice" -lt 1 ]] || [[ "$site_choice" -gt "${#site_array[@]}" ]]; then
    error "Selección inválida."
    return 1
  fi

  local TARGET_SITE="${site_array[$((site_choice-1))]}"
  info "Sitio: $TARGET_SITE"

  # ─── Listar apps instaladas en el sitio ───
  section_header "📦 DETECTANDO APPS INSTALADAS"

  local installed_apps
  installed_apps=$(docker compose --project-name "$PROJECT_NAME" exec -T backend bash -c \
    "bench --site '$TARGET_SITE' list-apps 2>/dev/null | tr -d '\r'" || echo "")

  if [[ -z "$installed_apps" ]]; then
    error "No se pudieron obtener las apps instaladas."
    return 1
  fi

  local app_array=()
  local i=1
  echo ""
  info "Apps instaladas en '$TARGET_SITE':"
  while IFS= read -r app; do
    [[ -z "$app" ]] && continue
    printf "       [%d] %s\n" "$i" "$app"
    app_array+=("$app")
    ((i++))
  done <<< "$installed_apps"
  echo ""

  local app_choice
  read -rp "    👉 Selecciona la app a eliminar: " app_choice

  if ! [[ "$app_choice" =~ ^[0-9]+$ ]] || [[ "$app_choice" -lt 1 ]] || [[ "$app_choice" -gt "${#app_array[@]}" ]]; then
    error "Selección inválida."
    return 1
  fi

  local APP_NAME="${app_array[$((app_choice-1))]}"

  # ─── Validar que no sea app del sistema ───
  local system_apps=("frappe" "erpnext")
  for sys_app in "${system_apps[@]}"; do
    if [[ "$APP_NAME" == "$sys_app" ]]; then
      error "No se puede eliminar la app del sistema '$APP_NAME'."
      return 1
    fi
  done

  info "App seleccionada: $APP_NAME"

  # ─── Verificar dependencias ───
  section_header "🔍 VERIFICANDO DEPENDENCIAS"

  local dependencies
  dependencies=$(docker compose --project-name "$PROJECT_NAME" exec -T backend bash -c \
    "grep -r \"'$APP_NAME'\" /home/frappe/frappe-bench/apps/*/setup.py /home/frappe/frappe-bench/apps/*/pyproject.toml 2>/dev/null | grep -v \"^/home/frappe/frappe-bench/apps/$APP_NAME\" || true" | tr -d '\r')

  if [[ -n "$dependencies" ]]; then
    warning "⚠️  Otras apps dependen de '$APP_NAME':"
    echo "$dependencies" | sed 's/^/       /'
    echo ""
    if ! confirm "¿Deseas continuar anyway"; then
      warning "Eliminación cancelada."
      return 0
    fi
  else
    success "No se detectaron dependencias críticas."
  fi

  # ─── Nivel de eliminación ───
  echo ""
  colorize "yellow" "    Nivel de eliminación:"
  echo "       [1] Desinstalar del sitio (conserva archivos de la app)"
  echo "       [2] Desinstalar + eliminar archivos (eliminación completa)"
  echo ""

  local delete_level
  read -rp "    👉 Selecciona [1/2]: " delete_level

  if [[ "$delete_level" != "1" && "$delete_level" != "2" ]]; then
    error "Opción inválida."
    return 1
  fi

  # ─── Resumen ───
  echo ""
  section_header "📋 RESUMEN DE ELIMINACIÓN"
  info "Sitio:           $TARGET_SITE"
  info "App:             $APP_NAME"
  if [[ "$delete_level" == "1" ]]; then
    info "Acción:          Desinstalar del sitio (archivos conservados)"
  else
    info "Acción:          Eliminación completa (sitio + archivos)"
  fi
  echo ""

  warning "⚠️  ADVERTENCIA: Esta acción no se puede deshacer fácilmente."
  echo ""

  if ! confirm "¿Confirmas la eliminación"; then
    warning "Operación cancelada."
    return 0
  fi

  # ─── PASO 1: Desinstalar del sitio ───
  section_header "🗑️  PASO 1/4: DESINSTALANDO DEL SITIO"

  info "Ejecutando bench uninstall-app..."
  local uninstall_output
  uninstall_output=$(docker compose --project-name "$PROJECT_NAME" exec -T backend \
    bench --site "$TARGET_SITE" uninstall-app "$APP_NAME" --force 2>&1)

  if echo "$uninstall_output" | grep -qiE "error|failed|traceback"; then
    error "Falló la desinstalación:"
    echo "$uninstall_output" | tail -20
    return 1
  fi
  success "App desinstalada del sitio."

  # ─── PASO 2: Limpiar apps.txt ───
  section_header "🧹 PASO 2/4: LIMPIANDO apps.txt"

  info "Removiendo '$APP_NAME' de apps.txt..."
  docker compose --project-name "$PROJECT_NAME" exec -T backend bash -c \
    "sed -i '/^$APP_NAME\$/d' /home/frappe/frappe-bench/sites/$TARGET_SITE/apps.txt"

  success "apps.txt actualizado."

  # ─── PASO 3: Eliminar archivos (si nivel 2) ───
  if [[ "$delete_level" == "2" ]]; then
    section_header "🗑️  PASO 3/4: ELIMINANDO ARCHIVOS"

    info "Eliminando archivos de la app del contenedor..."
    docker compose --project-name "$PROJECT_NAME" exec -T backend bash -c \
      "rm -rf /home/frappe/frappe-bench/apps/$APP_NAME"

    if [[ -d "$APPS_HOST_DIR/$APP_NAME" ]]; then
      info "Eliminando bind mount del host..."
      rm -rf "$APPS_HOST_DIR/$APP_NAME"

      local CUSTOM_COMPOSE="$GITOPS_DIR/compose.custom.yaml"
      if [[ -f "$CUSTOM_COMPOSE" ]]; then
        info "Removiendo bind mount del override..."
        sed -i "\|$APP_NAME:/home/frappe/frappe-bench/apps/$APP_NAME|d" "$CUSTOM_COMPOSE"
      fi
    fi

    success "Archivos eliminados."
  else
    section_header "⏭️  PASO 3/4: OMITIDO"
    info "Archivos conservados en /home/frappe/frappe-bench/apps/$APP_NAME"
  fi

  # ─── PASO 4: Rebuild y limpieza ───
  section_header "🔧 PASO 4/4: REBUILD Y LIMPIEZA"

  info "Ejecutando bench build..."
  docker compose --project-name "$PROJECT_NAME" exec backend bench build

  info "Limpiando caché..."
  docker compose --project-name "$PROJECT_NAME" exec backend \
    bench --site "$TARGET_SITE" clear-cache

  docker compose --project-name "$PROJECT_NAME" exec backend \
    bench --site "$TARGET_SITE" clear-website-cache

  success "Limpieza completada."

  # ─── Verificación final ───
  section_header "✅ VERIFICACIÓN FINAL"

  local final_apps
  final_apps=$(docker compose --project-name "$PROJECT_NAME" exec -T backend bash -c \
    "bench --site '$TARGET_SITE' list-apps 2>/dev/null | tr -d '\r'" || echo "")

  if echo "$final_apps" | grep -q "^$APP_NAME\$"; then
    error "⚠️  La app '$APP_NAME' aún aparece en list-apps."
    warning "Puede requerir reinicio del backend:"
    echo "       docker compose -p $PROJECT_NAME restart backend"
  else
    success "✅ App '$APP_NAME' eliminada correctamente."
  fi

  # ─── Resumen ───
  section_header "🎉 ELIMINACIÓN COMPLETADA"
  echo ""

  colorize "green" "    ╔═══════════════════════════════════════════════════════════╗"
  colorize "green" "    ║  ✅ App '$APP_NAME' eliminada                             ║"
  colorize "green" "    ╚═══════════════════════════════════════════════════════════╝"
  echo ""

  info "Apps restantes en '$TARGET_SITE':"
  echo "$final_apps" | sed 's/^/       /'
  echo ""

  if [[ "$delete_level" == "2" ]]; then
    info "💡 Si necesitas reinstalar la app, usa la opción [8] del menú."
  else
    info "💡 Los archivos de la app aún existen. Para eliminarlos completamente:"
    echo "       docker compose -p $PROJECT_NAME exec backend rm -rf /home/frappe/frappe-bench/apps/$APP_NAME"
  fi
  echo ""
  echo ""
  read -rp "    Presiona ENTER para volver al menú principal..."
}