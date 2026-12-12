#!/usr/bin/env bash
# =============================================================================
# build_local.sh — copia LOCAL (WSL) del build de imagen de la suite Maesred.
#
# Origen: apps/maesred_energy/deploy/scripts/build.sh del repo maesred_energy.
# NO reemplaza al original y NO lo modifica: es una copia para construir la
# imagen en este PC con Docker Desktop, sin /home/maesred y sin sudo.
#
# Diferencias deliberadas frente al original:
#   1. Rutas propias: todo vive en $HOME/build-local/work. No usa PLATFORM_DIR,
#      BUILD_DIR ni GITOPS_DIR (aunque estén exportadas con rutas del servidor,
#      se ignoran).
#   2. Reutiliza la caché de Docker y la invalida con CACHE_BUST en vez de
#      --no-cache: mismo código fresco, bastante menos tiempo. Con --no-cache
#      se puede forzar el comportamiento del original.
#   3. Preflight: docker daemon, buildx, arquitectura amd64, espacio libre real
#      (WSL, C: y disco virtual de Docker), git y python3.
#   4. Log completo en $HOME/build-local/work/logs y MANIFEST con el commit de
#      frappe_docker usado (para poder reproducir la imagen).
#   5. Falla en 5 segundos si el token no puede leer el repo privado, en vez de
#      fallar 30 minutos después dentro del build.
#
# Uso:
#   ./build_local.sh --check                 # solo preflight + plan (no construye)
#   ./build_local.sh                         # interactivo
#   ./build_local.sh --all                   # todas las apps, preguntando versión
#   VERSION=16.56.0 ./build_local.sh --all --yes
#   GITHUB_TOKEN=<GITHUB_TOKEN> VERSION=16.56.0 ./build_local.sh --all --yes
#   GITHUB_TOKEN_FILE=~/.tok VERSION=16.56.0 ./build_local.sh --all --yes
#
# Variables: VERSION, APPS, MAESRED_BRANCH, FRAPPE_BRANCH, BUILD_ROOT,
#            IMAGE_NAME, DOCKER_USER, GITHUB_TOKEN, GITHUB_TOKEN_FILE
# =============================================================================
set -Eeuo pipefail

BUILD_ROOT="${BUILD_ROOT:-$HOME/build-local/work}"
LOG_DIR="$BUILD_ROOT/logs"
FRAPPE_DOCKER_DIR="$BUILD_ROOT/frappe_docker"
APPS_JSON=""

DOCKER_USER="${DOCKER_USER:-linelrodelo}"
IMAGE_NAME="${IMAGE_NAME:-erpnext16_suite}"
MAESRED_REPO="${MAESRED_REPO:-github.com/rodelolinel/maesred_energy.git}"
MAESRED_BRANCH="${MAESRED_BRANCH:-main}"
LAB17025_REPO="${LAB17025_REPO:-github.com/rodelolinel/maesred_17025.git}"
LAB17025_BRANCH="${LAB17025_BRANCH:-main}"
FRAPPE_BRANCH="${FRAPPE_BRANCH:-version-16}"
FRAPPE_PATH="https://github.com/frappe/frappe"
ALL_APPS="erpnext,crm,hrms,blog,print_designer,builder,maesred,lab17025"

# ─── Refs deterministas (versions.env en la raíz del repo) ───────────────────
SUITE_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
if [[ -f "$SUITE_ROOT/versions.env" ]]; then
  # Los archivos del repo viven en /mnt/c y pueden quedar con CRLF (una edición
  # desde Windows basta). Un \r al final del ref no falla al clonar: hace que
  # `git ls-remote <url> v16.65.0\r` devuelva vacío con exit 0, y bench lo
  # reporta como «Invalid branch or tag» — un error que no señala la causa.
  # Se descarta cualquier \r al cargar, venga del editor que venga.
  # shellcheck disable=SC1091
  source <(tr -d '\r' < "$SUITE_ROOT/versions.env")
  FRAPPE_BRANCH="${FRAPPE_REF:-$FRAPPE_BRANCH}"
  MAESRED_BRANCH="${MAESRED_REF:-$MAESRED_BRANCH}"
  LAB17025_BRANCH="${LAB17025_REF:-$LAB17025_BRANCH}"
fi
# Segundo cinturón: aunque el ref llegue por entorno, sin CR.
FRAPPE_BRANCH="${FRAPPE_BRANCH%$'\r'}"
ERPNEXT_BRANCH="${ERPNEXT_REF:-version-16}"
CRM_BRANCH="${CRM_REF:-main}"
HRMS_BRANCH="${HRMS_REF:-version-16}"
BLOG_BRANCH="${BLOG_REF:-develop}"
PD_BRANCH="${PD_REF:-main}"
BUILDER_BRANCH="${BUILDER_REF:-v1.40.0}"

APPS="${APPS:-}"
VERSION="${VERSION:-}"
CHECK_ONLY=0
ASSUME_YES=0
FORCE_NO_CACHE=0

c_info(){ printf '  ℹ️  %s\n' "$*"; }
c_ok(){   printf '  ✅ %s\n' "$*"; }
c_warn(){ printf '  ⚠️  %s\n' "$*" >&2; }
c_err(){  printf '  ❌ %s\n' "$*" >&2; }
hdr(){    printf '\n\033[1;36m═══ %s ═══\033[0m\n' "$*"; }

usage(){ awk 'NR>1{if($0 !~ /^#/) exit; sub(/^# ?/,""); print}' "$0"; }

cleanup(){ [[ -n "$APPS_JSON" && -f "$APPS_JSON" ]] && rm -f "$APPS_JSON" || true; }
trap cleanup EXIT INT TERM

for arg in "$@"; do
  case "$arg" in
    --check)    CHECK_ONLY=1 ;;
    --yes|-y)   ASSUME_YES=1 ;;
    --all)      APPS="$ALL_APPS" ;;
    --no-cache) FORCE_NO_CACHE=1 ;;
    -h|--help)  usage; exit 0 ;;
    *) c_err "Argumento no reconocido: $arg"; exit 2 ;;
  esac
done

# Devuelve GB libres (1 decimal) de una ruta, o vacío si no se puede medir.
gb_free(){ df -Pk "$1" 2>/dev/null | awk 'NR==2{printf "%.1f", $4/1048576}'; }

# ─── Preflight ───────────────────────────────────────────────────────────────
preflight(){
  hdr "PREFLIGHT (entorno local)"
  local problems=0

  mkdir -p "$BUILD_ROOT" "$LOG_DIR"

  command -v git     >/dev/null 2>&1 || { c_err "Falta git";     problems=$((problems+1)); }
  command -v python3 >/dev/null 2>&1 || { c_err "Falta python3"; problems=$((problems+1)); }
  command -v docker  >/dev/null 2>&1 || { c_err "Falta docker";  problems=$((problems+1)); }

  if ! docker info >/dev/null 2>&1; then
    c_err "El daemon de Docker no responde (¿Docker Desktop apagado?)"
    problems=$((problems+1))
  else
    c_ok "Docker: $(docker info --format '{{.ServerVersion}}') | CPU: $(docker info --format '{{.NCPU}}') | RAM: $(docker info --format '{{.MemTotal}}' | awk '{printf "%.1f GB", $1/1073741824}')"
    local arch; arch=$(docker info --format '{{.Architecture}}')
    if [[ "$arch" == "x86_64" || "$arch" == "amd64" ]]; then
      c_ok "Arquitectura: ${arch} (nativa, igual que el servidor)"
    else
      c_warn "Arquitectura ${arch}: se construirá con emulación (muy lento)"
    fi
    if docker buildx version >/dev/null 2>&1; then
      c_ok "buildx: $(docker buildx version | awk '{print $2}')"
    else
      c_err "Falta el plugin buildx"; problems=$((problems+1))
    fi

    # Espacio dentro del disco virtual de Docker (no es el espacio real de C:).
    local d_free
    d_free=$(docker run --rm --network none --pull=never --entrypoint df alpine:latest -Pk / 2>/dev/null \
             | awk 'NR==2{printf "%.1f", $4/1048576}') || true
    [[ -n "${d_free:-}" ]] && c_info "Disco virtual de Docker: ${d_free} GB libres (crece sobre C:)"
  fi

  # Espacio real: sistema de archivos del workspace en WSL y volumen C: de Windows.
  local ws_free="" c_free=""
  ws_free=$(gb_free "$BUILD_ROOT"); [[ -n "$ws_free" ]] || ws_free="?"
  c_free=$(gb_free /mnt/c); [[ -n "$c_free" ]] || c_free="?"

  local tight=0
  if [[ "$ws_free" != "?" ]] && awk "BEGIN{exit !($ws_free < 3)}"; then
    c_err "Espacio insuficiente en $BUILD_ROOT: ${ws_free} GB (necesita ≥3 GB para el clon)"
    problems=$((problems+1))
  fi
  if [[ "$c_free" != "?" ]] && awk "BEGIN{exit !($c_free < 25)}"; then
    c_warn "C: tiene ${c_free} GB libres: la imagen pesa ~7-8 GB y Docker necesita margen (≥25 GB recomendado)"
    tight=1
  fi
  (( tight )) || c_ok "Espacio en C: (Windows): ${c_free} GB libres"$'\n'"  ℹ️  Espacio en $BUILD_ROOT (WSL): ${ws_free} GB libres"

  (( problems == 0 )) || { c_err "Preflight con ${problems} problema(s). No se construye nada."; exit 1; }
  c_ok "Preflight OK — directorio de trabajo: $BUILD_ROOT"
}

# ─── Selección de apps y versión ─────────────────────────────────────────────
pick_inputs(){
  hdr "PARÁMETROS"

  if [[ -z "$VERSION" ]]; then
    if (( CHECK_ONLY )); then
      c_info "Versión: sin indicar (se pregunta al construir; ej. VERSION=16.56.0)"
    elif (( ASSUME_YES )); then
      c_err "Falta VERSION (ej: VERSION=16.56.0 ./build_local.sh --all)"
      exit 1
    else
      read -rp "    📦 Versión de la SUITE (ej: 16.56.0): " VERSION || true
    fi
  fi
  if [[ -n "$VERSION" ]]; then
    VERSION="${VERSION,,}"
  elif (( ! CHECK_ONLY )); then
    c_err "La versión es obligatoria."
    exit 1
  fi
  IMAGE_TAG="${DOCKER_USER}/${IMAGE_NAME}:V${VERSION:-<versión>}"

  if [[ -z "$APPS" ]]; then
    if (( ASSUME_YES || CHECK_ONLY )); then
      APPS="$ALL_APPS"
    else
      local erp crm hrms blog pd builder maes lab
      echo ""
      echo "    Selecciona las apps a INCLUIR EN LA IMAGEN:"
      read -rp "    📦 ¿Incluir ERPNext? [Y/n]: " erp || true
      read -rp "    📦 ¿Incluir Frappe CRM? [y/N]: " crm || true
      read -rp "    👥 ¿Incluir Frappe HRMS? [y/N]: " hrms || true
      read -rp "    📦 ¿Incluir Frappe BLOG? [y/N]: " blog || true
      read -rp "    🖨️  ¿Incluir Print Designer? [y/N]: " pd || true
      read -rp "    🎨 ¿Incluir Frappe Builder? [y/N]: " builder || true
      read -rp "    ⚡ ¿Incluir Maesred Energy? [Y/n]: " maes || true
      read -rp "    🔬 ¿Incluir Lab 17025? [Y/n]: " lab || true
      local list=()
      [[ "${erp:-y}"     =~ ^[Yy] ]] && list+=(erpnext)
      [[ "${crm:-n}"     =~ ^[Yy] ]] && list+=(crm)
      [[ "${hrms:-n}"    =~ ^[Yy] ]] && list+=(hrms)
      [[ "${blog:-n}"    =~ ^[Yy] ]] && list+=(blog)
      [[ "${pd:-n}"      =~ ^[Yy] ]] && list+=(print_designer)
      [[ "${builder:-n}" =~ ^[Yy] ]] && list+=(builder)
      [[ "${maes:-y}"    =~ ^[Yy] ]] && list+=(maesred)
      [[ "${lab:-y}"     =~ ^[Yy] ]] && list+=(lab17025)
      ((${#list[@]})) || { c_err "No elegiste ninguna app."; exit 1; }
      APPS=$(IFS=,; echo "${list[*]}")
    fi
  fi

  local a
  for a in ${APPS//,/ }; do
    case "$a" in
      erpnext|crm|hrms|blog|print_designer|builder|maesred|lab17025) ;;
      *) c_err "App desconocida: $a (válidas: $ALL_APPS)"; exit 2 ;;
    esac
  done

  c_info "Imagen:   $IMAGE_TAG"
  c_info "Apps:     $APPS"
  c_info "Rama app: $MAESRED_BRANCH"
}

# ─── Token + validación temprana ─────────────────────────────────────────────
prepare_token(){
  MAESRED_URL="https://${MAESRED_REPO}"
  LAB17025_URL="https://${LAB17025_REPO}"
  GITHUB_TOKEN="${GITHUB_TOKEN:-}"
  local need_token=0
  [[ ",$APPS," == *",maesred,"* ]] && need_token=1
  [[ ",$APPS," == *",lab17025,"* ]] && need_token=1
  (( need_token )) || return 0

  # Token desde archivo (para build desatendido / nohup). Mejor que -exportar-
  # lo: se borra el archivo al terminar y no queda en el historial de shell.
  if [[ -z "$GITHUB_TOKEN" && -n "${GITHUB_TOKEN_FILE:-}" ]]; then
    if [[ -r "$GITHUB_TOKEN_FILE" ]]; then
      GITHUB_TOKEN=$(tr -d '[:space:]' < "$GITHUB_TOKEN_FILE")
    else
      c_err "No puedo leer GITHUB_TOKEN_FILE=$GITHUB_TOKEN_FILE"
      exit 1
    fi
  fi

  if [[ -z "$GITHUB_TOKEN" ]]; then
    if (( ASSUME_YES )); then
      c_err "Se pidió una app privada y no hay GITHUB_TOKEN ni GITHUB_TOKEN_FILE."
      exit 1
    fi
    read -rsp "    🔑 Token de GitHub (read-only; acceso a ambos repos): " GITHUB_TOKEN || true
    echo ""
    [[ -n "$GITHUB_TOKEN" ]] || { c_err "Sin token no se puede clonar el repositorio privado."; exit 1; }
  fi
  [[ ",$APPS," == *",maesred,"* ]] && MAESRED_URL="https://${GITHUB_TOKEN}@${MAESRED_REPO}"
  [[ ",$APPS," == *",lab17025,"* ]] && LAB17025_URL="https://${GITHUB_TOKEN}@${LAB17025_REPO}"

  local repos=()
  [[ ",$APPS," == *",maesred,"* ]] && repos+=("$MAESRED_REPO:$MAESRED_BRANCH")
  [[ ",$APPS," == *",lab17025,"* ]] && repos+=("$LAB17025_REPO:$LAB17025_BRANCH")
  local repo_url branch repo
  for repo in "${repos[@]}"; do
    repo_url="https://${GITHUB_TOKEN}@${repo%:*}"
    branch="${repo#*:}"
    if GIT_TERMINAL_PROMPT=0 timeout 30 git ls-remote "$repo_url" "$branch" >/dev/null 2>&1; then
      c_ok "Token válido: lee ${repo%:*} rama ${branch}"
    else
      c_err "El token no puede leer ${repo%:*} (rama ${branch}). Revisa permiso/expiración."
      exit 1
    fi
  done
}

# ─── apps.json ───────────────────────────────────────────────────────────────
write_apps_json(){
  APPS_JSON=$(mktemp "$BUILD_ROOT/apps-json.XXXXXX")
  chmod 600 "$APPS_JSON"
  APPS_LIST="$APPS" MAESRED_URL="$MAESRED_URL" MAESRED_BRANCH="$MAESRED_BRANCH" \
  LAB17025_URL="$LAB17025_URL" LAB17025_BRANCH="$LAB17025_BRANCH" \
  FRAPPE_BRANCH="$FRAPPE_BRANCH" ERPNEXT_BRANCH="$ERPNEXT_BRANCH" \
  CRM_BRANCH="$CRM_BRANCH" HRMS_BRANCH="$HRMS_BRANCH" BLOG_BRANCH="$BLOG_BRANCH" \
  PD_BRANCH="$PD_BRANCH" BUILDER_BRANCH="$BUILDER_BRANCH" python3 - "$APPS_JSON" <<'PY'
import json, os, sys
urls = {
    "erpnext":        ("https://github.com/frappe/erpnext",        os.environ["ERPNEXT_BRANCH"]),
    "crm":            ("https://github.com/frappe/crm",            os.environ["CRM_BRANCH"]),
    "hrms":           ("https://github.com/frappe/hrms",           os.environ["HRMS_BRANCH"]),
    "blog":           ("https://github.com/frappe/blog",           os.environ["BLOG_BRANCH"]),
    "print_designer": ("https://github.com/frappe/print_designer", os.environ["PD_BRANCH"]),
    "builder":        ("https://github.com/frappe/builder",        os.environ["BUILDER_BRANCH"]),
}
data = []
for name in [a.strip() for a in os.environ["APPS_LIST"].split(",") if a.strip()]:
    if name == "maesred":
        data.append({"url": os.environ["MAESRED_URL"], "branch": os.environ["MAESRED_BRANCH"]})
    elif name == "lab17025":
        data.append({"url": os.environ["LAB17025_URL"], "branch": os.environ["LAB17025_BRANCH"]})
    else:
        url, branch = urls[name]
        data.append({"url": url, "branch": branch})
with open(sys.argv[1], "w", encoding="utf-8") as fh:
    json.dump(data, fh, indent=2)
PY
  local n
  n=$(python3 -c 'import json,sys;print(len(json.load(open(sys.argv[1]))))' "$APPS_JSON")
  c_ok "apps.json generado (${n} apps, token oculto)"
  if [[ -n "${GITHUB_TOKEN:-}" ]]; then
    sed "s|${GITHUB_TOKEN}|***TOKEN***|g" "$APPS_JSON" | sed 's/^/      /'
  else
    sed 's/^/      /' "$APPS_JSON"
  fi
}

# ─── Clonar frappe_docker (shallow) ──────────────────────────────────────────
clone_frappe_docker(){
  if [[ -d "$FRAPPE_DOCKER_DIR" ]]; then
    case "$FRAPPE_DOCKER_DIR" in
      "$BUILD_ROOT"/frappe_docker) rm -rf -- "$FRAPPE_DOCKER_DIR" ;;
      *) c_err "Ruta inesperada, no borro: $FRAPPE_DOCKER_DIR"; exit 1 ;;
    esac
  fi
  c_info "Clonando frappe_docker (depth 1)..."
  git clone --depth 1 --quiet https://github.com/frappe/frappe_docker.git "$FRAPPE_DOCKER_DIR"
  FRAPPE_DOCKER_SHA=$(git -C "$FRAPPE_DOCKER_DIR" rev-parse HEAD)
  c_ok "frappe_docker en ${FRAPPE_DOCKER_SHA:0:10}"
}

# ─── Build ───────────────────────────────────────────────────────────────────
run_build(){
  hdr "CONSTRUYENDO $IMAGE_TAG"
  local log="$LOG_DIR/build_$(date +%Y%m%d_%H%M%S).log"
  local cache_args
  if (( FORCE_NO_CACHE )); then
    cache_args=(--no-cache)
    c_info "Modo: sin caché (como el original, lento)"
  else
    cache_args=(--build-arg "CACHE_BUST=$(date +%s)")
    c_info "Modo: caché + CACHE_BUST (base reutilizada, código de apps fresco)"
  fi
  c_info "Log: $log"
  local BASE_TAG="${IMAGE_TAG}-base"
  cd "$FRAPPE_DOCKER_DIR"

  if ! docker buildx build \
        --progress=plain \
        --platform linux/amd64 \
        --load \
        "${cache_args[@]}" \
        --secret=id=apps_json,src="$APPS_JSON" \
        --build-arg "FRAPPE_PATH=$FRAPPE_PATH" \
        --build-arg "FRAPPE_BRANCH=$FRAPPE_BRANCH" \
        --tag "$BASE_TAG" \
        --file images/custom/Containerfile . 2>&1 | tee "$log"; then
    c_err "Falló el build. Últimas líneas del log:"
    tail -25 "$log" | sed 's/^/      /'
    c_err "Log completo: $log"
    exit 1
  fi
  c_ok "Imagen base construida: $BASE_TAG"

  # ─── Capa final: procps para Flow ───
  if [[ -f "$SUITE_ROOT/flow/Containerfile" ]]; then
    c_info "Aplicando capa Flow (procps)..."
    if ! docker buildx build --progress=plain --platform linux/amd64 --load \
          --build-arg BASE_IMAGE="$BASE_TAG" \
          --tag "$IMAGE_TAG" \
          --file "$SUITE_ROOT/flow/Containerfile" "$SUITE_ROOT/flow" 2>&1 | tee -a "$log"; then
      c_err "Falló la capa Flow. Log: $log"
      exit 1
    fi
  else
    docker tag "$BASE_TAG" "$IMAGE_TAG"
  fi
  docker rmi "$BASE_TAG" >/dev/null 2>&1 || true
  c_ok "Imagen construida: $IMAGE_TAG"
}

# ─── Verificación + MANIFEST ─────────────────────────────────────────────────
verify(){
  hdr "VERIFICACIÓN"
  docker run --rm "$IMAGE_TAG" ls /home/frappe/frappe-bench/apps/ | sed 's/^/      /'

  if [[ ",$APPS," == *",maesred,"* ]]; then
    if docker run --rm "$IMAGE_TAG" test -d /home/frappe/frappe-bench/apps/maesred_energy; then
      c_ok "maesred_energy presente en apps/"
    else
      c_err "maesred_energy NO está en la imagen (revisa token/rama)"; exit 1
    fi
    if docker run --rm "$IMAGE_TAG" /home/frappe/frappe-bench/env/bin/python -c "import maesred_energy; print('import OK:', maesred_energy.__file__)"; then
      c_ok "maesred_energy importa desde el env"
    else
      c_err "La app está en apps/ pero no importa desde el env (bench setup requirements)"; exit 1
    fi
  fi

  if [[ ",$APPS," == *",lab17025,"* ]]; then
    if docker run --rm "$IMAGE_TAG" test -d /home/frappe/frappe-bench/apps/lab17025; then
      c_ok "lab17025 presente en apps/"
    else
      c_err "lab17025 NO está en la imagen (revisa token/rama)"; exit 1
    fi
    if docker run --rm "$IMAGE_TAG" /home/frappe/frappe-bench/env/bin/python -c "import lab17025; print('import OK:', lab17025.__file__)"; then
      c_ok "lab17025 importa desde el env"
    else
      c_err "La app está en apps/ pero no importa desde el env (bench setup requirements)"; exit 1
    fi
  fi

  c_info "Versiones:"
  docker run --rm "$IMAGE_TAG" bash -c 'cd /home/frappe/frappe-bench && bench version' | sed 's/^/      /'

  c_info "Flow (procps + binario):"
  if docker run --rm "$IMAGE_TAG" ps --version 2>/dev/null | sed 's/^/      /'; then
    c_ok "procps presente"
  else
    c_err "Falta procps (ps) en la imagen — Flow no funcionará"; exit 1
  fi
  if docker run --rm "$IMAGE_TAG" /home/frappe/frappe-bench/env/bin/flow --help >/dev/null 2>&1; then
    c_ok "flow responde --help"
  else
    c_warn "flow --help no respondió (revisar en el sitio)"
  fi

  {
    echo "fecha=$(date -Iseconds)"
    echo "imagen=$IMAGE_TAG"
    echo "apps=$APPS"
    echo "frappe_branch=$FRAPPE_BRANCH"
    echo "lab17025_branch=$LAB17025_BRANCH"
    echo "frappe_docker_commit=$FRAPPE_DOCKER_SHA"
    echo "cache=$([[ $FORCE_NO_CACHE -eq 1 ]] && echo no-cache || echo cache+cache_bust)"
  } >> "$BUILD_ROOT/MANIFEST"
  c_ok "Registrado en $BUILD_ROOT/MANIFEST"
}

# ─── Resumen final ───────────────────────────────────────────────────────────
summary(){
  hdr "LISTO"
  docker images --format "{{.Repository}}:{{.Tag}}  {{.Size}}  {{.CreatedSince}}" | grep -F "${IMAGE_NAME}:" || true
  echo ""
  c_info "Probar la imagen:"
  echo "      docker run --rm $IMAGE_TAG bench version"
  echo ""
  c_info "Publicarla (solo si el servidor la descargará desde Docker Hub):"
  echo "      docker login"
  echo "      docker push $IMAGE_TAG"
  echo ""
  c_warn "Publicar al servidor es un salto de versión: backup + ensayo local primero (docs/05-actualizacion-de-imagen.md)."
  if [[ -n "${GITHUB_TOKEN:-}" ]]; then
    c_warn "El token quedó en esta sesión de shell: ciérrala al terminar."
  fi
}

# ─── main ────────────────────────────────────────────────────────────────────
preflight
pick_inputs

if (( CHECK_ONLY )); then
  hdr "PLAN (--check: no se construye nada)"
  c_info "Directorio de trabajo: $BUILD_ROOT"
  c_info "Clon de frappe_docker: $FRAPPE_DOCKER_DIR"
  c_info "Logs:                   $LOG_DIR"
  c_info "Manifiesto:             $BUILD_ROOT/MANIFEST"
  c_info "Tag:                    $IMAGE_TAG"
  c_info "Apps:                   $APPS"
  if [[ ",$APPS," == *",maesred,"* || ",$APPS," == *",lab17025,"* ]]; then
    c_info "Token:                  necesario (repos privados), se pide oculto"
  else
    c_info "Token:                  no necesario"
  fi
  c_ok "Todo listo. Ejecuta sin --check para construir."
  exit 0
fi

prepare_token
write_apps_json
clone_frappe_docker
run_build
verify
summary
