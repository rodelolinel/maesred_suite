"""Siembra el modelo de embeddings de la plataforma en Flow (idempotente).

Crea o corrige `Flow Model: Maesred Embedding` y deja `Flow Knowledge Settings`
apuntando a él con la dimensión **sondeada**, no escrita a mano.

Por qué así (no basta con crear el registro):

1. `flow_model.py::_apply_provider()` re-prefija `model_id` con el proveedor
   vinculado en cada guardado. Con `provider = custom_openai`, litellm recibe
   `custom_openai/...` y no tiene mapeo de embeddings → `Unmapped LLM provider`.
   Por eso el modelo va **sin proveedor**, con `base_url` y clave en el propio modelo.
2. `_sync_embedding_dimension()` no vuelve a sondear si el modelo no cambió y ya
   hay dimensión guardada: si el proveedor cambia la anchura, la búsqueda se rompe
   en silencio. Aquí se borra la dimensión antes de guardar (fuerza el sondeo) y se
   verifica contra la anchura esperada, fallando cerrado.

Uso (dentro del contenedor backend):

    SITE=17025.maesred.com FLOW_API_KEY_FILE=/tmp/flow_key \
      /home/frappe/frappe-bench/env/bin/python /tmp/seed_embeddings.py

Variables: SITE (obligatoria), FLOW_API_KEY o FLOW_API_KEY_FILE (obligatoria),
FLOW_MODEL_ID (def. openai/Maes-Embeddings), FLOW_BASE_URL
(def. https://omni.maesred.com/v1), FLOW_DIM (def. 3072).
"""

import json
import os
import sys

import frappe

MODELO = "Maesred Embedding"
SITES_PATH = os.environ.get("SITES_PATH", "/home/frappe/frappe-bench/sites")


def _clave() -> str:
    if os.environ.get("FLOW_API_KEY"):
        return os.environ["FLOW_API_KEY"].strip()
    ruta = os.environ.get("FLOW_API_KEY_FILE")
    if ruta and os.path.isfile(ruta):
        with open(ruta, encoding="utf-8") as fh:
            return fh.read().strip()
    raise SystemExit("falta FLOW_API_KEY o FLOW_API_KEY_FILE")


def main() -> int:
    site = os.environ.get("SITE")
    if not site:
        raise SystemExit("falta SITE")
    model_id = os.environ.get("FLOW_MODEL_ID", "openai/Maes-Embeddings")
    base_url = os.environ.get("FLOW_BASE_URL", "https://omni.maesred.com/v1")
    dim_esperada = int(os.environ.get("FLOW_DIM", "3072"))
    api_key = _clave()

    frappe.init(site=site, sites_path=SITES_PATH)
    frappe.connect()
    frappe.flags.ignore_permissions = True

    # ── 1. Flow Model ────────────────────────────────────────────────────────
    existente = frappe.db.exists("Flow Model", MODELO)
    doc = frappe.get_doc("Flow Model", MODELO) if existente else frappe.new_doc("Flow Model")
    doc.title = MODELO
    doc.enabled = 1
    doc.embedding = 1
    doc.provider = None          # sin proveedor: evita el re-prefijo de _apply_provider
    doc.model_id = model_id      # ya trae su prefijo válido de litellm (openai/…)
    doc.base_url = base_url
    doc.api_key = api_key
    doc.save(ignore_permissions=True)
    frappe.db.commit()

    doc = frappe.get_doc("Flow Model", MODELO)
    prefijado = doc.model_id != model_id
    if prefijado:
        raise SystemExit(
            "el model_id quedó re-prefijado (%r); ¿hay un Flow Provider vinculado?" % doc.model_id
        )

    # ── 2. Flow Knowledge Settings (fuerza el sondeo) ───────────────────────
    ks = frappe.get_single("Flow Knowledge Settings")
    ks.embedding_model = MODELO
    ks.search_type = ks.search_type or "Hybrid"
    ks.chunk_size = ks.chunk_size or 1000
    ks.chunk_overlap = ks.chunk_overlap or 200
    ks.embedding_dimension = 0    # borrar para que _sync_embedding_dimension sondee
    ks.save(ignore_permissions=True)
    frappe.db.commit()

    # ── 3. Verificación real: el mismo camino que usa el índice ─────────────
    from frappe.flow.knowledge.embedder import embed_texts

    vectores = embed_texts(["verificación de dimensión", "segunda cadena de control"])
    anchos = sorted({len(v) for v in vectores})
    if anchos != [dim_esperada]:
        raise SystemExit(
            "dimensión inconsistente: %r (esperado %d). Revisar el alias del proveedor."
            % (anchos, dim_esperada)
        )

    ks.reload()
    if int(ks.embedding_dimension or 0) != dim_esperada:
        frappe.db.set_value(
            "Flow Knowledge Settings", "Flow Knowledge Settings",
            "embedding_dimension", dim_esperada,
        )
        frappe.db.commit()
        ks.reload()

    print(json.dumps({
        "sitio": site,
        "modelo": MODELO,
        "model_id": doc.model_id,
        "proveedor": doc.provider or None,
        "base_url": doc.base_url,
        "clave_len": len(api_key),
        "settings": {
            "embedding_model": ks.embedding_model,
            "embedding_dimension": int(ks.embedding_dimension or 0),
            "search_type": ks.search_type,
            "chunk_size": ks.chunk_size,
            "chunk_overlap": ks.chunk_overlap,
        },
        "vectores_de_prueba": len(vectores),
        "anchos": anchos,
    }, ensure_ascii=False, indent=2))
    return 0


if __name__ == "__main__":
    sys.exit(main())
