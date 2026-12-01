#!/usr/bin/env bash
# =============================================================================
# MÓDULO: Crear Nueva App Frappe (Desarrollo con Bind Mount)
# =============================================================================
module_create_app() {
  section_header "🛠️  CREAR NUEVA APP FRAPPE"

  # ─── Rutas de la plataforma ───
  local PLATFORM_DIR="${PLATFORM_DIR:-/home/maesred/plataforma/frappe}"
  local GITOPS_DIR="${GITOPS_DIR:-${PLATFORM_DIR}/gitops}"
  local APPS_DIR="${APPS_DIR:-${PLATFORM_DIR}/apps}"
  local PROJECT_NAME="erpnext"
  local APPS_HOST_DIR="$APPS_DIR"

  # ─── Verificar contenedores ───
  if ! docker compose --project-name "$PROJECT_NAME" ps 2>/dev/null | grep -q "Up"; then
    error "Los contenedores de ERPNext no están corriendo."
    info "Ejecuta la opción [3] del menú primero."
    return 1
  fi

  # ─── Detectar sitio activo ───
  local active_site
  active_site=$(get_active_site 2>/dev/null || echo "")

  local sites_list
  sites_list=$(docker compose --project-name "$PROJECT_NAME" exec -T backend bash -c \
    "find /home/frappe/frappe-bench/sites/ -mindepth 1 -maxdepth 1 -type d -exec basename {} \; | grep -v '^assets$'" | tr -d '\r')

  if [[ -z "$sites_list" ]]; then
    error "No hay sitios disponibles. Crea uno primero (opción [6])."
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

  local prompt="    👉 Selecciona el sitio donde instalar la app"
  [[ -n "$default_choice" ]] && prompt="$prompt [Enter = $default_choice]"
  prompt="$prompt: "
  local site_choice
  read -rp "$prompt" site_choice

  # Enter = sitio activo
  if [[ -z "$site_choice" && -n "$default_choice" ]]; then
    site_choice="$default_choice"
  fi

  if ! [[ "$site_choice" =~ ^[0-9]+$ ]] || [[ "$site_choice" -lt 1 ]] || [[ "$site_choice" -gt "${#site_array[@]}" ]]; then
    error "Selección inválida."
    return 1
  fi

  local TARGET_SITE="${site_array[$((site_choice-1))]}"
  info "Sitio destino: $TARGET_SITE"

  # ... el resto del módulo queda EXACTAMENTE igual ...
}