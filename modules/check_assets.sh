#!/usr/bin/env bash
# =============================================================================
# MÓDULO: Verificar que los assets se sirven correctamente
# =============================================================================
module_check_assets() {
  section_header "🔍 VERIFICANDO ASSETS"

  local PROJECT="erpnext"

  # ─── Detectar sitio activo ───
  local SITE_NAME
  SITE_NAME=$(get_active_site)
  if [[ -z "$SITE_NAME" ]]; then
    error "No se detectó ningún sitio activo."
    error "💡 Crea un sitio con la opción [6] o revisa $ACTIVE_SITE_FILE"
    read -rp "    Presiona ENTER para volver al menú principal..."
    return 1
  fi
  info "🎯 Sitio activo: ${SITE_NAME}"
  echo ""

  # 1. Backend ve los assets
  info "1. Backend → /home/frappe/frappe-bench/sites/assets/"
  docker compose --project-name "$PROJECT" exec -T backend \
    ls /home/frappe/frappe-bench/sites/assets/frappe/dist/js/ 2>/dev/null | head -3 \
    && success "Backend OK" || error "Backend NO ve los assets"

  # 2. Frontend ve los assets
  info "2. Frontend → /home/frappe/frappe-bench/sites/assets/"
  docker compose --project-name "$PROJECT" exec -T frontend \
    ls /home/frappe/frappe-bench/sites/assets/frappe/dist/js/ 2>/dev/null | head -3 \
    && success "Frontend OK" || error "Frontend NO ve los assets"

  # 3. Nginx los sirve al navegador (con Host correcto)
  info "3. Nginx → /assets/frappe/dist/js/frappe-web.bundle.js"
  local status
  status=$(curl -s -o /dev/null -w "%{http_code}" \
    -H "Host: ${SITE_NAME}" \
    http://localhost:8080/assets/frappe/dist/js/frappe-web.bundle.js)
  if [[ "$status" == "200" ]]; then
    success "Nginx OK (HTTP 200)"
  else
    error "Nginx NO sirve los assets (HTTP $status)"
  fi

  # 4. Login del sitio (con Host correcto)
  info "4. Nginx → /login (sitio: ${SITE_NAME})"
  local login_status
  login_status=$(curl -s -o /dev/null -w "%{http_code}" \
    -H "Host: ${SITE_NAME}" \
    http://localhost:8080/login)
  if [[ "$login_status" == "200" ]]; then
    success "Login OK (HTTP 200)"
  else
    warning "Login responde HTTP $login_status"
  fi

  echo ""
  read -rp "    Presiona ENTER para volver al menú principal..."
}