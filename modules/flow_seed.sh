#!/usr/bin/env bash
# =============================================================================
# MÓDULO: siembra del modelo de embeddings de Flow en un sitio
#
# Deja `Flow Model: Maesred Embedding` + `Flow Knowledge Settings` como los
# necesita la plataforma: sin proveedor vinculado (para que no re-prefije el
# model_id), base_url y clave en el propio modelo, y dimensión sondeada.
#
# Uso:
#   FLOW_API_KEY_FILE=/ruta/clave.txt bash modules/flow_seed.sh <sitio> [contenedor]
#
#   - FLOW_API_KEY_FILE: archivo con la clave (una línea). También se admite
#     FLOW_API_KEY. La clave NUNCA se imprime: se copia al contenedor, se usa y
#     se borra del contenedor al terminar.
#   - <sitio>:   17025.maesred.com, ensayo.maesred.local, www.maesred.com, …
#   - contenedor: por defecto `erpnext-backend-1` (en local: maesred-local-backend-1)
#
# Idempotente: correrlo dos veces deja el mismo estado.
# =============================================================================
set -Eeuo pipefail

SUITE_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SITIO="${1:?uso: FLOW_API_KEY_FILE=... bash modules/flow_seed.sh <sitio> [contenedor]}"
CONTENEDOR="${2:-erpnext-backend-1}"

if [[ -n "${FLOW_API_KEY_FILE:-}" ]]; then
    [[ -f "$FLOW_API_KEY_FILE" ]] || { echo "no existe $FLOW_API_KEY_FILE" >&2; exit 1; }
    CLAVE="$(tr -d '[:space:]' < "$FLOW_API_KEY_FILE")"
else
    CLAVE="${FLOW_API_KEY:-}"
fi
[[ -n "$CLAVE" ]] || { echo "falta FLOW_API_KEY_FILE o FLOW_API_KEY" >&2; exit 1; }

echo "== sembrando Flow en $SITIO (contenedor $CONTENEDOR)"

# La clave viaja por stdin al contenedor; no queda en la línea de comandos.
printf '%s' "$CLAVE" | docker exec -i "$CONTENEDOR" bash -c 'cat > /tmp/flow_key && chmod 600 /tmp/flow_key'
docker cp "$SUITE_DIR/flow/seed_embeddings.py" "$CONTENEDOR:/tmp/seed_embeddings.py" >/dev/null

set +e
docker exec -e "SITE=$SITIO" -e FLOW_API_KEY_FILE=/tmp/flow_key \
    -e "FLOW_MODEL_ID=${FLOW_MODEL_ID:-openai/Maes-Embeddings}" \
    -e "FLOW_BASE_URL=${FLOW_BASE_URL:-https://omni.maesred.com/v1}" \
    -e "FLOW_DIM=${FLOW_DIM:-3072}" \
    "$CONTENEDOR" /home/frappe/frappe-bench/env/bin/python /tmp/seed_embeddings.py
RC=$?
set -e

# Limpieza: la clave no se queda en el contenedor.
docker exec "$CONTENEDOR" rm -f /tmp/flow_key /tmp/seed_embeddings.py >/dev/null 2>&1 || true

if [[ $RC -ne 0 ]]; then
    echo "FALLÓ la siembra en $SITIO (rc=$RC)" >&2
    exit $RC
fi
echo "== OK: $SITIO"
