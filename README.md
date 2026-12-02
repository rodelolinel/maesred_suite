# maesred_suite — suite de operaciones Frappe/ERPNext de Maesred

Scripts que construyen la imagen, instalan sitios, restauran backups y publican
imágenes en Docker Hub. **Son la única fuente de verdad de la plataforma**: la
cadena de confianza es Git → `build.sh` → `install.sh` → `restore.sh`.

## Uso

```bash
bash suite-manager.sh          # menú interactivo (11 operaciones + [12] clientes Lab 17025)
```

Módulos (`modules/`):

| Módulo | Función |
|---|---|
| `build.sh` | Imagen Docker con apps seleccionables (incluye Flow en dos etapas) |
| `build_local.sh` | Build para el stack local (mismo apps.json, sin publicar) |
| `publish.sh` | Push a Docker Hub |
| `install.sh` | Instalación en servidor (compose + apps) |
| `backup.sh` | Full stack (perfil 4) |
| `restore.sh` | Restore de full stack / sitio |
| `create_site.sh` / `delete_site.sh` | Alta/baja de sitios |
| `create_app.sh` / `delete_app.sh` | Alta/baja de apps |
| `check_assets.sh` | Diagnóstico de assets |
| `dev_menu.sh` | Menú de desarrollo |
| `client_implementation.sh` | Implementación de clientes Lab 17025 (sitio nuevo + seed) |

## Reglas

- Versiones de apps: `versions.lock` (en este repo: `erpnext_suite/versions.lock`). Tags/SHAs exactos, nunca ramas móviles.
- Flow: `flow/Containerfile` (instala `procps`) y `flow/compose.fragment.yaml`
  (servicio `flow-server` persistente). El build de dos etapas se activa en F4.
- Nunca secretos en el repo. El token de GitHub se pide por teclado y vive solo
  en memoria durante el build.
- Los paquetes de backup van a `Hermes/backups` (ver su README); este repo no
  guarda backups.
- Evidencia de tareas de plataforma: `evidencias/`.

## Versión

`v0.9.2` (2026-12-01) — refs deterministas desde `versions.env`, build en dos
etapas con capa Flow (`procps`), `versions.lock` con lab17025 v1.0.0 y targets de
la imagen **V16.62.0** (frappe v16.62.0 · erpnext v16.61.0 · hrms v16.60.1 ·
crm v1.92.0 · print_designer v1.6.7 · builder v1.40.0 pin manual).
Base v0.9.0: primera versión canónica (base 17025 + `client_implementation.sh` +
menú [12]).
