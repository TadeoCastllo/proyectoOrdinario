#!/usr/bin/env bash
# indexar.sh — recorre un directorio y genera datos/indice.tsv
#
# Columnas del índice (separadas por TAB):
#   1 ruta  2 nombre  3 extension  4 tamaño_bytes  5 fecha_epoch
#   6 propietario  7 permisos  8 mime
#
# Uso: indexar.sh [opciones] DIRECTORIO
#   -p N            profundidad máxima (find -maxdepth)
#   -e PATRON       excluir directorios con ese nombre (repetible).
#                   Por defecto se excluyen .git y node_modules.
#   -E              no aplicar las exclusiones por defecto
#   -n              reindexado incremental (solo procesa lo nuevo/modificado)
#   -M              no detectar el tipo MIME (más rápido)
#   -C              no generar el índice de contenido (palabras.tsv)
#   -q              silencioso
#
# Imprime líneas "ETAPA k/N mensaje" que la GUI usa para la barra de progreso.

set -o pipefail
LIB="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DATOS="${DATOS:-$LIB/../datos}"
mkdir -p "$DATOS"
DATOS="$(cd "$DATOS" && pwd)"

INDICE="$DATOS/indice.tsv"
META="$DATOS/indice.meta"
ERRORES="$DATOS/errores.log"

profundidad=""
excluir=()
por_defecto=1
incremental=0
con_mime=1
con_contenido=1
silencioso=0

uso() { awk 'NR > 1 && /^#/ { sub(/^# ?/, ""); print; next } NR > 1 { exit }' "$0"; exit "${1:-0}"; }

while getopts ":p:e:EnMCqh" op; do
    case $op in
        p) [[ $OPTARG =~ ^[0-9]+$ ]] || { echo "Profundidad inválida: $OPTARG" >&2; exit 2; }
           profundidad=$OPTARG ;;
        e) excluir+=("$OPTARG") ;;
        E) por_defecto=0 ;;
        n) incremental=1 ;;
        M) con_mime=0 ;;
        C) con_contenido=0 ;;
        q) silencioso=1 ;;
        h) uso 0 ;;
        :) echo "La opción -$OPTARG necesita un valor" >&2; exit 2 ;;
        *) echo "Opción desconocida: -$OPTARG" >&2; uso 2 ;;
    esac
done
shift $((OPTIND - 1))

DIR="${1:-}"
[[ -n $DIR ]] || { echo "Falta el directorio a indexar" >&2; uso 2; }
[[ -d $DIR ]] || { echo "No es un directorio: $DIR" >&2; exit 1; }
DIR="$(cd "$DIR" && pwd)"          # ruta absoluta: los symlinks de la vista lo necesitan

(( por_defecto )) && excluir+=(.git node_modules)

total_etapas=$(( 2 + con_mime + con_contenido ))
etapa=0
msg() {
    etapa=$((etapa + 1))
    (( silencioso )) || echo "ETAPA $etapa/$total_etapas $*"
}

# Si el índice anterior era de otra raíz, el incremental no tiene sentido.
if (( incremental )); then
    raiz_anterior=$(sed -n 's/^raiz=//p' "$META" 2>/dev/null)
    if [[ ! -s $INDICE || $raiz_anterior != "$DIR" ]]; then
        (( silencioso )) || echo "Aviso: no hay índice previo de $DIR; se hace indexado completo."
        incremental=0
    fi
fi

tmp=$(mktemp -d "${TMPDIR:-/tmp}/indexar.XXXXXX")
trap 'rm -rf "$tmp"' EXIT

# ---------------------------------------------------------------------------
# 1) Recorrido: un solo find saca todos los metadatos.
# ---------------------------------------------------------------------------
msg "Recorriendo $DIR"

args=("$DIR")
[[ -n $profundidad ]] && args+=(-maxdepth "$profundidad")
if (( ${#excluir[@]} )); then
    args+=( \( )
    for i in "${!excluir[@]}"; do
        (( i > 0 )) && args+=(-o)
        args+=(-name "${excluir[$i]}")
    done
    args+=( \) -type d -prune -o )
fi
# Los nombres con TAB o salto de línea romperían el formato TSV: se omiten
# y se cuentan aparte.
TAB=$'\t'; NL=$'\n'
args+=(-type f \( -name "*$TAB*" -o -name "*$NL*" \) -printf 'x\n' -o
       -type f -printf '%p\t%f\t%s\t%T@\t%u\t%m\n')

find "${args[@]}" 2>"$ERRORES" > "$tmp/crudo"

grep -v $'\t' "$tmp/crudo" | wc -l > "$tmp/omitidos"
grep $'\t' "$tmp/crudo" |
awk -F'\t' 'BEGIN { OFS = "\t" }
{
    n = $2
    ext = (match(n, /\.[^.]+$/) && RSTART > 1) ? tolower(substr(n, RSTART + 1)) : "sin_ext"
    if (tolower(n) ~ /.\.tar\.(gz|bz2|xz|zst)$/) ext = "tar." ext   # extensión compuesta
    print $1, $2, ext, $3, int($4), $5, $6
}' > "$tmp/meta"

n_archivos=$(wc -l < "$tmp/meta")
n_errores=$(wc -l < "$ERRORES")
n_omitidos=$(cat "$tmp/omitidos")

# ---------------------------------------------------------------------------
# 2) MIME real con `file`, por lotes y en paralelo (xargs -0 -P).
#    En modo incremental se reutiliza el MIME de los archivos sin cambios.
# ---------------------------------------------------------------------------
: > "$tmp/mimes"
if (( con_mime )); then
    if (( incremental )); then
        # Archivo pendiente = no estaba en el índice o cambió su fecha/tamaño.
        awk -F'\t' 'NR == FNR { vieja[$1] = $4 FS $5; mime[$1] = $8; next }
                    !(($1 in vieja) && vieja[$1] == $4 FS $5 && mime[$1] != "") { print $1 }' \
            "$INDICE" "$tmp/meta" > "$tmp/pendientes"
        awk -F'\t' 'NR == FNR { vieja[$1] = $4 FS $5; mime[$1] = $8; next }
                    ($1 in vieja) && vieja[$1] == $4 FS $5 && mime[$1] != "" { print $1 "\t" mime[$1] }' \
            "$INDICE" "$tmp/meta" > "$tmp/mimes"
    else
        cut -f1 "$tmp/meta" > "$tmp/pendientes"
    fi
    n_pend=$(wc -l < "$tmp/pendientes")
    msg "Detectando tipo MIME de $n_pend archivo(s)"
    nproc=$(nproc 2>/dev/null || echo 2)
    # -r: no escapar acentos. `file --print0` produce "ruta\0: tipo/mime"; el \0 separa sin ambigüedad.
    tr '\n' '\0' < "$tmp/pendientes" |
        xargs -0 -r -n 200 -P "$nproc" file -r --mime-type --print0 -- 2>/dev/null |
        tr '\0' '\t' |
        awk -F'\t' '{ m = $2; sub(/^:[ ]*/, "", m); print $1 "\t" m }' >> "$tmp/mimes"
fi

# ---------------------------------------------------------------------------
# 3) Unir metadatos + MIME y escribir el índice de forma atómica.
# ---------------------------------------------------------------------------
msg "Escribiendo índice"
awk -F'\t' 'BEGIN { OFS = "\t" }
    FILENAME == ARGV[1] { mime[$1] = $2; next }   # (NR==FNR falla si "mimes" está vacío)
    { print $0, (($1 in mime) ? mime[$1] : "-") }' \
    "$tmp/mimes" "$tmp/meta" > "$tmp/indice"
mv "$tmp/indice" "$INDICE"

{
    echo "raiz=$DIR"
    echo "fecha=$(date +%s)"
    echo "archivos=$n_archivos"
    echo "errores=$n_errores"
    echo "omitidos=$n_omitidos"
    echo "profundidad=${profundidad:-sin_limite}"
    echo "excluidos=${excluir[*]}"
} > "$META"

# ---------------------------------------------------------------------------
# 4) Índice invertido de contenido (Perl).
# ---------------------------------------------------------------------------
if (( con_contenido )); then
    msg "Indexando contenido de los documentos"
    inc=(); (( incremental )) && inc=(--incremental); (( silencioso )) && inc+=(--silencioso)
    perl "$LIB/palabras.pl" "${inc[@]}" --datos "$DATOS" || echo "Aviso: falló el índice de contenido" >&2
fi

if (( ! silencioso )); then
    echo "Listo: $n_archivos archivos indexados en $INDICE"
    (( n_errores ))  && echo "  $n_errores error(es) de acceso (ver $ERRORES)"
    (( n_omitidos )) && echo "  $n_omitidos archivo(s) omitido(s) por tener TAB o salto de línea en el nombre"
fi
exit 0
