# Implementación de clientes Lab 17025

Módulo nuevo de la suite:

```text
modules/client_implementation.sh
```

Se accede desde:

```text
suite-manager.sh → [12] Implementación de clientes Lab 17025
```

No modifica los módulos existentes. Solo se agregó el menú en `suite-manager.sh`.

## Pasos

1. **Diagnóstico previo**  
   Verifica Docker y el stack `erpnext`.

2. **Crear sitio del cliente**  
   Ejecuta `bench new-site` con `lab17025` instalado, habilita scheduler y registra el sitio activo.

3. **Instalar y migrar Lab 17025**  
   Verifica la app, instala si falta, ejecuta `migrate` y limpia caché.

4. **Cargar configuración y seed**  
   Copia el JSON exportado por Lab 17025 y ejecuta `provision_cliente` primero en seco. Solo con confirmación aplica los cambios.

5. **Revisión y aprobación**  
   Calidad revisa métodos, reglas, formatos, roles, equipos y QC. La suite no aprueba nada automáticamente.

6. **Validación técnica**  
   Verifica apps instaladas y caché.

7. **Backup de cierre**  
   Genera backup con archivos y lo copia a `PLATFORM_DIR/backups/implementacion_<sitio>_<fecha>`.

8. **Estado**  
   Muestra sitio, configuración y archivo de estado.

## Estado local

```text
PLATFORM_DIR/implementaciones/current.env
```

Contiene:

```text
IMPL_SITE
IMPL_CONFIG
```

## Regla de seguridad

La importación crea métodos, reglas y formatos en **Borrador**. La aprobación es un acto de Calidad en el sitio, no de la suite.

## Requisitos

- El stack debe estar arriba con proyecto `erpnext`.
- La imagen debe incluir `lab17025` para el perfil Laboratorio 17025.
- El JSON de configuración se exporta desde Lab 17025; no incluye datos transaccionales ni credenciales.
