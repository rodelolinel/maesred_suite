#!/usr/bin/env bash
# =============================================================================
# MÓDULO: Publicar Imagen en Docker Hub
# =============================================================================

module_publish() {
    section_header "📤 PUBLICACIÓN EN DOCKER HUB"

    local DOCKER_USER="linelrodelo"
    local IMAGE_NAME="erpnext16_suite"

    # ─── Listar imágenes ───
    local images
    images=$(list_local_images "${DOCKER_USER}/${IMAGE_NAME}")

    if [[ -z "$images" ]]; then
        error "No se encontraron imágenes locales de ${DOCKER_USER}/${IMAGE_NAME}"
        info "Primero construye una imagen (opción [1])"
        return 1
    fi

    info "Imágenes locales disponibles:"
    echo ""
    echo "$images" | nl -w4 -s'  ) '
    echo ""

    # ─── Seleccionar ───
    local total
    total=$(echo "$images" | wc -l)

    read -rp "    👉 Selecciona el número de la imagen a publicar: " choice

    if ! [[ "$choice" =~ ^[0-9]+$ ]] || [[ "$choice" -lt 1 ]] || [[ "$choice" -gt "$total" ]]; then
        error "Selección inválida"
        return 1
    fi

    local selected
    selected=$(echo "$images" | sed -n "${choice}p")

    info "Imagen seleccionada: ${selected}"

    # ─── Verificar login ───
    if ! docker info 2>/dev/null | grep -q "Username"; then
        warning "No has iniciado sesión en Docker Hub"
        if confirm "¿Deseas iniciar sesión ahora"; then
            docker login || { error "Login fallido"; return 1; }
        else
            error "Se requiere login para continuar"
            return 1
        fi
    fi

    # ─── Push ───
    echo ""
    info "Publicando ${selected}..."
    echo ""

    docker push "$selected"

    success "Imagen publicada exitosamente: ${selected}"

    echo ""
    read -rp "    Presiona ENTER para volver al menú principal..."
}