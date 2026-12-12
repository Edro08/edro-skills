# `fix-go-vulns.ps1`

Audita y opcionalmente remedia vulnerabilidades en múltiples servicios Go usando `govulncheck`. Por defecto opera en modo auditoría (`-Audit`) y genera un reporte Markdown (`go-vulns-report.md`) con guardado incremental y soporte de ejecución paralela (`-Jobs`) y reanudación (`-Resume`).

## Ciclo seguro de módulos (`tidy → upgrade → tidy`)

En todos los modos con cambios (`-Fix`, `-FixStdlib`, `-GoVersion`, `-UpgradeAll`), el script aplica siempre la secuencia completa para evitar errores de caché y desajustes en `go.sum`:

1. **Pre-tidy**: `go mod tidy -go=<ver>` (si se indicó `-GoVersion` o `-FixStdlib` detectó fix de `stdlib`) o `go mod tidy` para sanear `go.mod`/`go.sum` antes de actualizar.
2. **Upgrade**: `go get -u ./...` (con `-UpgradeAll`) o `go get <mod>@<fixed_version>` (quirúrgico con `-Fix`).
3. **Post-tidy**: `go mod tidy` final (validando `$LASTEXITCODE`) antes de correr `go vet`, `go test` y el re-escaneo de `govulncheck`.

## Requisitos

- Windows PowerShell 5.1+ o PowerShell 7+
- `go` en el `PATH`
- `govulncheck` en el `PATH` o en `%GOPATH%\bin` (puede instalarse automáticamente con `-InstallTool`)

## Parámetros

| Parámetro | Tipo | Default | Descripción |
| --- | --- | --- | --- |
| `-Path` | `string` | `.` | Ruta raíz donde buscar módulos (`go.mod`). |
| `-Services` | `string[]` | `@()` | Filtra solo las carpetas/servicios indicados. |
| `-Audit` | `switch` | `false` | Fuerza modo solo auditoría (comportamiento base si no se pasan flags de cambio). |
| `-Fix` | `switch` | `false` | Actualiza de forma quirúrgica módulos de terceros con `fixed_version` (`go get <mod>@<ver>`). |
| `-FixStdlib` | `switch` | `false` | Sube `go@<fixed_version>` cuando `govulncheck` reporta vulnerabilidades en `stdlib`. |
| `-GoVersion` | `string` | `""` | Ejecuta `go mod tidy -go=<ver>` para fijar o subir la versión de Go en `go.mod`. |
| `-UpgradeAll` | `switch` | `false` | Ejecuta el combo completo: `go mod tidy` *(o `go mod tidy -go=<ver>`)* → `go get -u ./...` → `go mod tidy`. |
| `-InstallTool` | `switch` | `false` | Instala `govulncheck` automáticamente si no está disponible. |
| `-Race` | `switch` | `false` | Usa `go test -race ./...` en la verificación posterior. |
| `-SkipTests` | `switch` | `false` | Omite `go test` tras actualizar (solo corre `go vet ./...`). |
| `-Jobs` | `int` | `1` | Número de workers en paralelo (`RunspacePool`, compatible con PS 5.1 y 7+). Recomendado `4` (3–5 según CPU/RAM) para >10 repos. |
| `-Resume` | `switch` | `false` | Lee el `-OutFile` existente y omite servicios ya marcados como `Clean` o `Fixed`, ejecutando solo pendientes o fallidos. |
| `-OutFile` | `string` | `go-vulns-report.md` | Ruta del reporte Markdown de salida (se actualiza incrementalmente tras cada servicio). |
| `-Console` | `switch` | `false` | Imprime el resumen en consola en lugar de escribir el `.md`. |
| `-Depth` | `int` | `1` | Profundidad de búsqueda de archivos `go.mod`. |

## Ejemplos de uso manual

Auditar todos los servicios Go (instalando `govulncheck` si falta):

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File "<path-to-skill>/scripts/fix-go-vulns.ps1" -Path "." -Audit -InstallTool
```

Remediación quirúrgica de dependencias + tests:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File "<path-to-skill>/scripts/fix-go-vulns.ps1" -Path "." -Fix
```

Remediación incluyendo `stdlib`:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File "<path-to-skill>/scripts/fix-go-vulns.ps1" -Path "." -Fix -FixStdlib
```

Fijar versión de Go en `go.mod`:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File "<path-to-skill>/scripts/fix-go-vulns.ps1" -Path "." -GoVersion "1.25.0"
```

Flujo clásico de actualización general en paralelo (ideal para 10–50+ repos):

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File "<path-to-skill>/scripts/fix-go-vulns.ps1" -Path "." -GoVersion "1.25.0" -UpgradeAll -Jobs 4
```

Reanudar una corrida interrumpida (omite repos ya `Clean` o `Fixed` en `go-vulns-report.md`):

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File "<path-to-skill>/scripts/fix-go-vulns.ps1" -Path "." -GoVersion "1.25.0" -UpgradeAll -Jobs 4 -Resume
```

## Estrategia en 2 Fases para flotas grandes (>10 repos)

Cuando se trabaja sobre decenas de servicios Go (ej. 20–50+ repos), **no** delegues todos los repos directamente a agentes desde el inicio ni los proceses en serie en un solo contexto:

1. **Fase 1 — Barrido masivo en PowerShell paralelo (0 tokens LLM):**
   - Ejecuta `fix-go-vulns.ps1` con `-Jobs 4` (3–4 en equipos de 16 GB RAM; hasta 5 en 32 GB+).
   - El script resuelve automáticamente el ~70–85% de los repos (`Clean` / `Fixed`), guarda progreso incremental en `go-vulns-report.md` (reanudable con `-Resume`) y genera al final la lista **`## Needs AI / Manual Follow-up`**.
2. **Fase 2 — Subagentes por oleadas solo para los repos fallidos:**
   - Toma únicamente los servicios de **`Needs AI / Manual Follow-up`** (`Partial/Check tests`, `Remaining`, `Manual`).
   - Divide esos repos en lotes de **máx. 5 repos por subagente** (usa **3** si hay *breaking changes* en código Go).
   - Lanza oleadas de **máx. 5 subagentes en paralelo** (espera a que termine una oleada antes de lanzar la siguiente).
   - Entrega a cada subagente solo sus servicios asignados (filtrables con `-Services svc1,svc2,...`), nunca el reporte completo de toda la flota, y consolida el resumen al finalizar.

## Comandos Go equivalentes (manual)

Auditoría de vulnerabilidades:

```bash
govulncheck -format json ./...
```

Actualizar módulo vulnerable puntual (modo `-Fix`):

```bash
go get <modulo>@<fixed_version>
```

Actualizar versión de Go para `stdlib` (modo `-FixStdlib`):

```bash
go get go@<fixed_version>
```

Fijar versión de Go en `go.mod` (modo `-GoVersion`):

```bash
go mod tidy -go=<version>
```

Actualizar todas las dependencias (modo `-UpgradeAll`):

```bash
go get -u ./...
```

Limpiar `go.mod` y `go.sum`:

```bash
go mod tidy
```

Análisis estático:

```bash
go vet ./...
```

Ejecutar tests:

```bash
go test ./...
```

Ejecutar tests con detector de race conditions (`-Race`):

```bash
go test -race ./...
```

Re-verificar vulnerabilidades:

```bash
govulncheck ./...
```
