#!/usr/bin/env bash
# =============================================================================
# MÓDULO: Build de Imagen ERPNext 16 Suite (CON maesred_energy opcional)
# Referencia corregida de `build.sh` del repo de plataforma.
# Cambios frente al original: token solo si se incluye la app, URL con token,
# sin fugas del token en pantalla/ficheros y verificación del app en la imagen.
# =============================================================================
module_build() {
    section_header "🐳 CREACIÓN DE IMAGEN DOCKER"
    local DOCKER_USER="linelrodelo"
    local IMAGE_NAME="erpnext16_suite"
    local FRAPPE_DOCKER_DIR="${BUILD_DIR}/frappe_docker"
    local MAESRED_REPO="github.com/rodelolinel/maesred_energy.git"
    local MAESRED_BRANCH="main"
    local LAB17025_REPO="github.com/rodelolinel/maesred_17025.git"
    local LAB17025_BRANCH="main"
    # ─── Refs deterministas (versions.env si existe; tag = versión de Frappe) ───
    local SUITE_ROOT; SUITE_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
    if [[ -f "${SUITE_ROOT}/versions.env" ]]; then
        # shellcheck disable=SC1091
        source "${SUITE_ROOT}/versions.env"
    fi
    local FRAPPE_TAG="${FRAPPE_REF:-version-16}"
    local ERPNEXT_TAG="${ERPNEXT_REF:-version-16}"
    local CRM_TAG="${CRM_REF:-main}"
    local HRMS_TAG="${HRMS_REF:-version-16}"
    local BLOG_TAG="${BLOG_REF:-develop}"
    local PD_TAG="${PD_REF:-main}"
    local BUILDER_TAG="${BUILDER_REF:-v1.40.0}"
    MAESRED_BRANCH="${MAESRED_REF:-$MAESRED_BRANCH}"
    LAB17025_BRANCH="${LAB17025_REF:-$LAB17025_BRANCH}"
    # ─── Inputs ───
    read -rp "    📦 Versión de la SUITE (ej: 1.0.2): " VERSION
    VERSION=$(echo "$VERSION" | tr '[:upper:]' '[:lower:]')
    echo ""
    colorize "yellow" "    Selecciona las apps a INCLUIR EN LA IMAGEN:"
    echo "    (Si no las incluyes, la imagen será más liviana)"
    echo ""
    read -rp "    📦 ¿Incluir ERPNext? [Y/n]: " INSTALL_ERPNEXT_BUILD
    read -rp "    📦 ¿Incluir Frappe CRM? [y/N]: " INSTALL_CRM
    read -rp "    👥 ¿Incluir Frappe HRMS? [y/N]: " INSTALL_HRMS
    read -rp "    📦 ¿Incluir Frappe BLOG? [y/N]: " INSTALL_BLOG
    read -rp "    🖨️  ¿Incluir Print Designer? [y/N]: " INSTALL_PRINT_DESIGNER
    read -rp "    🎨 ¿Incluir Frappe Builder? [y/N]: " INSTALL_BUILDER
    read -rp "    ⚡ ¿Incluir Maesred Energy? [Y/n]: " INSTALL_MAESRED
    read -rp "    🔬 ¿Incluir Lab 17025? [Y/n]: " INSTALL_LAB17025
    echo ""
    INSTALL_ERPNEXT_BUILD=$(echo "${INSTALL_ERPNEXT_BUILD:-y}" | tr '[:upper:]' '[:lower:]')
    INSTALL_CRM=$(echo "$INSTALL_CRM" | tr '[:upper:]' '[:lower:]')
    INSTALL_HRMS=$(echo "$INSTALL_HRMS" | tr '[:upper:]' '[:lower:]')
    INSTALL_BLOG=$(echo "$INSTALL_BLOG" | tr '[:upper:]' '[:lower:]')
    INSTALL_PRINT_DESIGNER=$(echo "$INSTALL_PRINT_DESIGNER" | tr '[:upper:]' '[:lower:]')
    INSTALL_BUILDER=$(echo "$INSTALL_BUILDER" | tr '[:upper:]' '[:lower:]')
    INSTALL_MAESRED=$(echo "${INSTALL_MAESRED:-y}" | tr '[:upper:]' '[:lower:]')
    INSTALL_LAB17025=$(echo "${INSTALL_LAB17025:-y}" | tr '[:upper:]' '[:lower:]')
    # ─── Token SOLO si se incluye alguna app privada ───
    local MAESRED_URL="https://${MAESRED_REPO}"
    local LAB17025_URL="https://${LAB17025_REPO}"
    local GITHUB_TOKEN=""
    if [[ "$INSTALL_MAESRED" == "y" || "$INSTALL_LAB17025" == "y" ]]; then
        read -rsp "    🔑 Token de GitHub (read-only; acceso a ambos repos): " GITHUB_TOKEN
        echo ""
        if [[ -z "$GITHUB_TOKEN" ]]; then
            error "Se pidió incluir una app privada pero no se indicó token."
            return 1
        fi
        # El token va SOLO en memoria; nunca se imprime ni se escribe en disco
        [[ "$INSTALL_MAESRED" == "y" ]] && MAESRED_URL="https://${GITHUB_TOKEN}@${MAESRED_REPO}"
        [[ "$INSTALL_LAB17025" == "y" ]] && LAB17025_URL="https://${GITHUB_TOKEN}@${LAB17025_REPO}"
    fi
    # ─── Preparar entorno ───
    info "Preparando entorno de build en: $BUILD_DIR"
    mkdir -p "$BUILD_DIR" "$GITOPS_DIR"
    if [[ -d "$FRAPPE_DOCKER_DIR" ]]; then
        info "Eliminando frappe_docker anterior en $FRAPPE_DOCKER_DIR..."
        rm -rf "$FRAPPE_DOCKER_DIR"
    fi
    git clone https://github.com/frappe/frappe_docker.git "$FRAPPE_DOCKER_DIR"
    cd "$FRAPPE_DOCKER_DIR"
    # ─── apps.json en fichero temporal (contiene el token) ───
    local APPS_JSON
    APPS_JSON="$(mktemp /tmp/apps-json.XXXXXX)"
    chmod 600 "$APPS_JSON"
    trap 'rm -f "$APPS_JSON"' RETURN
    info "Generando apps.json (temporal, se borra al terminar)"
    echo "[" > "$APPS_JSON"
    local _added=0
    _append_app() {
        local file="$1" url="$2" branch="$3"
        [[ $_added -gt 0 ]] && sed -i '$ s/}$/},/' "$file"
        printf '  {\n    "url": "%s",\n    "branch": "%s"\n  }\n' "$url" "$branch" >> "$file"
        _added=$((_added + 1))
    }
    [[ "$INSTALL_ERPNEXT_BUILD" == "y" ]] && _append_app "$APPS_JSON" "https://github.com/frappe/erpnext" "$ERPNEXT_TAG"
    [[ "$INSTALL_CRM" == "y" ]]            && _append_app "$APPS_JSON" "https://github.com/frappe/crm" "$CRM_TAG"
    [[ "$INSTALL_HRMS" == "y" ]]           && _append_app "$APPS_JSON" "https://github.com/frappe/hrms" "$HRMS_TAG"
    [[ "$INSTALL_BLOG" == "y" ]]           && _append_app "$APPS_JSON" "https://github.com/frappe/blog" "$BLOG_TAG"
    [[ "$INSTALL_PRINT_DESIGNER" == "y" ]] && _append_app "$APPS_JSON" "https://github.com/frappe/print_designer" "$PD_TAG"
    [[ "$INSTALL_BUILDER" == "y" ]]        && _append_app "$APPS_JSON" "https://github.com/frappe/builder" "$BUILDER_TAG"
    [[ "$INSTALL_MAESRED" == "y" ]]        && _append_app "$APPS_JSON" "$MAESRED_URL" "$MAESRED_BRANCH"
    [[ "$INSTALL_LAB17025" == "y" ]]       && _append_app "$APPS_JSON" "$LAB17025_URL" "$LAB17025_BRANCH"
    echo "]" >> "$APPS_JSON"
    # ─── Mostrar SIN el token ───
    success "apps.json generado (token oculto):"
    if [[ -n "$GITHUB_TOKEN" ]]; then
        sed "s/${GITHUB_TOKEN}/***TOKEN***/g" "$APPS_JSON"
    else
        cat "$APPS_JSON"
    fi
    echo ""
    # ─── Build ───
    local IMAGE_TAG="${DOCKER_USER}/${IMAGE_NAME}:V${VERSION}"
    local BASE_TAG="${IMAGE_TAG}-base"
    info "Construyendo imagen: ${IMAGE_TAG}"
    info "Este proceso puede tardar varios minutos..."
    echo ""
    DOCKER_BUILDKIT=1 docker buildx build \
        --no-cache \
        --load \
        --secret=id=apps_json,src="$APPS_JSON" \
        --build-arg=FRAPPE_PATH=https://github.com/frappe/frappe \
        --build-arg=FRAPPE_BRANCH=${FRAPPE_TAG} \
        --tag="${BASE_TAG}" \
        --file=images/custom/Containerfile . || {
            error "Falló el build de la imagen."
            return 1
        }
    success "Imagen base construida: ${BASE_TAG}"

    # ─── Capa final: procps para Flow ───
    if [[ -f "${SUITE_ROOT}/flow/Containerfile" ]]; then
        info "Aplicando capa Flow (procps)..."
        docker buildx build --load \
            --build-arg BASE_IMAGE="${BASE_TAG}" \
            --tag="${IMAGE_TAG}" \
            --file="${SUITE_ROOT}/flow/Containerfile" "${SUITE_ROOT}/flow" || {
            error "Falló la capa Flow."
            return 1
        }
    else
        docker tag "${BASE_TAG}" "${IMAGE_TAG}"
    fi
    docker rmi "${BASE_TAG}" >/dev/null 2>&1 || true
    success "Imagen construida: ${IMAGE_TAG}"
    # ─── Verificación ───
    section_header "🔍 VERIFICACIÓN DE APPS"
    info "Aplicaciones instaladas:"
    docker run --rm "${IMAGE_TAG}" ls /home/frappe/frappe-bench/apps/
    echo ""
    if [[ "$INSTALL_MAESRED" == "y" ]]; then
        if docker run --rm "${IMAGE_TAG}" test -d /home/frappe/frappe-bench/apps/maesred_energy; then
            success "maesred_energy presente en la imagen ✅"
        else
            error "maesred_energy NO está en la imagen ❌ (revisa el token/rama)"
            return 1
        fi

        # La prueba definitiva: importa desde el python del ENV (worker y backend)
        if docker run --rm "${IMAGE_TAG}" \
            /home/frappe/frappe-bench/env/bin/python -c "import maesred_energy; print('import OK:', maesred_energy.__file__)"; then
            success "maesred_energy importa desde el env ✅ (adiós ModuleNotFoundError)"
        else
            error "La app está en apps/ pero NO importa desde el env ❌ (revisa 'bench setup requirements' en el build)"
            return 1
        fi

    fi

    if [[ "$INSTALL_LAB17025" == "y" ]]; then
        if docker run --rm "${IMAGE_TAG}" test -d /home/frappe/frappe-bench/apps/lab17025; then
            success "lab17025 presente en la imagen ✅"
        else
            error "lab17025 NO está en la imagen ❌ (revisa el token/rama)"
            return 1
        fi

        if docker run --rm "${IMAGE_TAG}" \
            /home/frappe/frappe-bench/env/bin/python -c "import lab17025; print('import OK:', lab17025.__file__)"; then
            success "lab17025 importa desde el env ✅"
        else
            error "La app está en apps/ pero NO importa desde el env ❌ (revisa 'bench setup requirements' en el build)"
            return 1
        fi
    fi
    if docker run --rm "${IMAGE_TAG}" ps --version >/dev/null 2>&1; then
        success "procps presente (Flow) ✅"
    else
        error "Falta procps (ps) en la imagen ❌ — Flow no funcionará"
        return 1
    fi
    info "Versiones detectadas:"
    docker run --rm "${IMAGE_TAG}" bash -c 'cd /home/frappe/frappe-bench && bench version'
    echo ""
    success "Build completado exitosamente"
    info "Para publicar esta imagen, usa la opción [2] del menú"
    info "⚠️ Usa un token fine-grained de solo lectura y RÓTALO tras el build."
}