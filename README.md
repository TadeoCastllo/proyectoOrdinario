# Motor de Búsqueda e Indexación de Documentos

Proyecto ordinario que usa **cada herramienta en lo que mejor hace**:

| Herramienta | Responsabilidad |
| :-- | :-- |
| **Shell (bash)** | orquesta todo, recorre el sistema de archivos (`find`, `file`, `xargs`, `md5sum`) |
| **awk** | estadísticas y reportes (texto, CSV, HTML) |
| **Perl** | índice invertido, búsqueda con ranking TF-IDF, taxonomía y GUI Perl/Tk |

## Inicio rápido

```bash
./generar_pruebas.sh            # crea ./pruebas con datos de demostración
./ordinario.sh                  # menú interactivo
```

O directo con flags:

```bash
./ordinario.sh -i pruebas                              # indexar
./ordinario.sh -b "redes tcp" --ext pdf,txt --min 100 --desde 2026-01-01 --orden tamaño
./ordinario.sh -r todos                                # todos los reportes en la terminal
./ordinario.sh -r todos -f html                        # ... o en reportes/*.html para imprimir
./ordinario.sh -t extension                            # vista virtual en ./vista
./ordinario.sh -g                                      # interfaz gráfica
./probar.sh                                            # 33 pruebas automáticas
```

## Requisitos

- `bash`, `find` (GNU, por `-printf`), `awk` (gawk o mawk), `perl` 5, `sort`, `xargs`, `md5sum`
- `file` — tipo MIME real (opcional: sin él usar `-M`)
- `pdftotext` (poppler-utils) — contenido de PDF (opcional)
- `unzip` — contenido de `.docx`/`.odt` (opcional)
- Perl/Tk para la GUI — `sudo dnf install perl-Tk` (Fedora/Nobara) o `sudo apt install perl-tk`

## Estructura

```
proyectoOrdinario/
├── ordinario.sh          # menú principal y CLI (-i, -r, -b, -t, -g)
├── generar_pruebas.sh    # árbol de prueba para la demo
├── probar.sh             # pruebas automáticas de punta a punta
├── lib/
│   ├── indexar.sh        # recorre directorios y genera el índice
│   ├── reportes.sh       # orquesta los reportes (sort, md5sum en paralelo)
│   ├── reportes.awk      # todas las estadísticas
│   ├── palabras.pl       # índice invertido de contenido
│   ├── buscar.pl         # motor de búsqueda
│   ├── taxonomia.pl      # organiza por nombre/fecha/tamaño/extensión
│   ├── Texto.pm          # normalización compartida (acentos, stopwords)
│   └── gui.pl            # interfaz Perl/Tk
├── datos/                # índices generados
├── reportes/             # salidas .csv / .html
└── vista/                # vista virtual de la taxonomía (symlinks)
```

## Formato de los datos

`datos/indice.tsv` (un registro por archivo, separado por TAB):

```
ruta  nombre  extension  tamaño_bytes  fecha_epoch  propietario  permisos  mime
```

| Archivo | Contenido |
| :-- | :-- |
| `indice.tsv` | metadatos de cada archivo |
| `indice.meta` | raíz indexada, fecha, número de archivos, errores de acceso |
| `palabras.tsv` | índice invertido: `palabra  ruta  frecuencia` |
| `docs.tsv` | `ruta  total_palabras  fecha  tamaño` (para TF-IDF y el incremental) |
| `errores.log` | errores de `find` (permisos denegados) |
| `movimientos_*.log` | movimientos de "organizar real", para deshacer |

## Módulos

### Indexación — `ordinario.sh -i DIR`

| Opción | Efecto |
| :-- | :-- |
| `-p N` | profundidad máxima (`find -maxdepth`) |
| `-e PATRON` | excluir carpetas (repetible); `.git` y `node_modules` se excluyen siempre, salvo con `-E` |
| `-n` | **incremental**: `file` y la lectura de contenido solo se hacen con lo nuevo o modificado (se compara fecha + tamaño con el índice anterior); lo borrado desaparece del índice |
| `-M` | no detectar el MIME |
| `-C` | no generar el índice de contenido |

Un solo `find -printf` saca todos los metadatos; `file --mime-type` corre por lotes en paralelo
(`xargs -0 -P`). Los nombres con TAB o salto de línea romperían el TSV, así que se omiten
y se cuentan aparte.

### Búsqueda — `ordinario.sh -b "CONSULTA" [filtros]`

- `redes tcp` → AND · `tcp OR udp` → OR · `redes -udp` → excluir · `red*` → prefijo
- Mayúsculas y acentos dan igual (`Canción` = `cancion`); se ignoran *stopwords* en español.
- `--modo ambos|contenido|nombre`, `--nombre REGEX`
- `--ext pdf,txt`, `--cat documentos,imagenes,...`, `--min 10K`, `--max 1G`,
  `--desde AAAA-MM-DD`, `--hasta AAAA-MM-DD`, `--propietario USUARIO`
- `--orden relevancia|tamaño|fecha|nombre|ruta`, `--asc`, `--desc`, `--limite N`
- **Ranking TF-IDF**: `puntaje = Σ (frecuencia / palabras_del_doc) · log(1 + N / docs_con_la_palabra)`,
  más un bonus si la palabra aparece en el nombre del archivo.
- Muestra la línea donde aparece la palabra (contexto).

Contenido indexado: texto plano y código (`txt md sh c py html csv json …`), HTML sin etiquetas,
PDF (`pdftotext`), `docx`/`odt` (`unzip`) y cualquier archivo que `file` reconozca como `text/*`.

### Reportes — `ordinario.sh -r TIPO [-f texto|csv|html] [-n N] [-d DIAS] [-o ARCHIVO]`

| Tipo | Contenido |
| :-- | :-- |
| `resumen` | espacio total, número de archivos, promedio, más grande, más antiguo/reciente, errores |
| `grandes` | top N archivos más grandes (`sort -t$'\t' -k4 -nr`) |
| `extensiones` / `categorias` | espacio por extensión / grupo lógico con barra ASCII `████░░ 42%` |
| `tamanos` | histograma por rangos (Diminuto … Enorme) |
| `fechas` | archivos por año/mes |
| `antiguos` | sin modificar en más de N días (`-d`, defecto 365) |
| `directorios` | top N directorios más pesados (acumulando subdirectorios) |
| `propietarios` | espacio por usuario |
| `sospechosos` | extensión que no coincide con el MIME real (ej. un `.png` que es texto) |
| `duplicados` | awk agrupa por tamaño → `md5sum` solo de los candidatos → espacio desperdiciado |
| `todos` | todo lo anterior |

`reportes.awk` usa solo awk POSIX (sin `asort`, `strftime` ni `gensub`), así funciona igual con
**gawk** (Fedora) y **mawk** (Debian/Ubuntu). Las fechas se calculan con el algoritmo
*days-from-civil* aplicando la zona horaria local.

### Taxonomía — `ordinario.sh -t CRITERIO [--modo vista|real] [--simular] [--arbol]`

| Criterio | Categorías |
| :-- | :-- |
| `extension` | Documentos, Imágenes, Código, Audio_Video, Comprimidos, Otros |
| `fecha` | Año → Mes (`2026/11-noviembre/`) |
| `tamano` | Diminuto (<10 KB), Pequeño (<1 MB), Mediano (<100 MB), Grande (<1 GB), Enorme |
| `nombre` | inicial A–Z, `0-9`, `Simbolos` |

1. **Vista virtual** (defecto): árbol de enlaces simbólicos en `vista/` (o `--destino`). Al
   regenerarla solo borra enlaces; se niega a usar una carpeta que no creó él mismo.
   Nombres repetidos se renombran `foto (2).jpg`.
2. **Organizar real** (`--modo real`): mueve los archivos dentro de la raíz indexada.
   Conviene correr antes `--simular`. Cada movimiento queda en `datos/movimientos_*.log`
   y `ordinario.sh -t deshacer` lo revierte.

`--arbol` muestra la previsualización del árbol sin cambiar nada.

### GUI — `ordinario.sh -g`

Cuatro pestañas (Indexar, Buscar, Reportes, Taxonomía). La GUI **llama a los mismos
scripts** que el CLI, así no se duplica lógica:

- **Indexar**: elegir carpeta (`chooseDirectory`), opciones y barra de progreso alimentada por
  las líneas `ETAPA k/N` de `indexar.sh` (lectura asíncrona con `fileevent`, la ventana no se congela).
- **Buscar**: consulta, filtros y lista de resultados; doble clic abre el archivo con `xdg-open`.
- **Reportes**: elegir reporte, verlo y exportarlo a texto/CSV/HTML.
- **Taxonomía**: previsualizar el árbol (`Tk::Tree`), aplicar y deshacer.

## Detalles cuidados

- Nombres con espacios, acentos y paréntesis: siempre entre comillas, `xargs -0`, rutas pasadas
  a los comandos sin shell desde Perl; nunca `for f in $(ls)`.
- Errores de permisos: `find` los manda a `datos/errores.log` y el resumen los cuenta.
- Rendimiento: `file` y `md5sum` por lotes y en paralelo; `md5sum` solo de archivos con
  tamaño repetido; la búsqueda solo lee del índice invertido las filas de las palabras buscadas.
- Escritura atómica del índice (archivo temporal + `mv`).
