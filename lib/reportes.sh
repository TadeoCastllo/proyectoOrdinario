#!/usr/bin/env bash
# reportes.sh — genera los reportes de reportes.awk a partir de datos/indice.tsv
#
# Uso: reportes.sh [opciones] TIPO
#   TIPO: resumen grandes extensiones categorias tamanos fechas antiguos
#         directorios propietarios sospechosos duplicados todos
#   -f FORMATO   texto (defecto) | csv | html
#   -n N         filas de los "top" (defecto 10)
#   -d DIAS      antigüedad para "antiguos" (defecto 365)
#   -o ARCHIVO   archivo de salida ("-" = pantalla). Por defecto, texto va a
#                la pantalla y csv/html se guardan en reportes/TIPO_FECHA.ext
set -o pipefail
LIB="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DATOS="${DATOS:-$LIB/../datos}"
REPORTES="${REPORTES:-$LIB/../reportes}"
INDICE="$DATOS/indice.tsv"
META="$DATOS/indice.meta"

TIPOS="resumen grandes extensiones categorias tamanos fechas antiguos directorios propietarios sospechosos duplicados"

formato=texto; top=10; dias=365; salida=""
uso() { awk 'NR > 1 && /^#/ { sub(/^# ?/, ""); print; next } NR > 1 { exit }' "$0"; exit "${1:-0}"; }

while getopts ":f:n:d:o:h" op; do
    case $op in
        f) formato=$OPTARG ;;
        n) top=$OPTARG ;;
        d) dias=$OPTARG ;;
        o) salida=$OPTARG ;;
        h) uso 0 ;;
        :) echo "La opción -$OPTARG necesita un valor" >&2; exit 2 ;;
        *) echo "Opción desconocida: -$OPTARG" >&2; uso 2 ;;
    esac
done
shift $((OPTIND - 1))
tipo="${1:-resumen}"

case $formato in texto|csv|html) ;; *) echo "Formato inválido: $formato" >&2; exit 2 ;; esac
[[ $top  =~ ^[0-9]+$ ]] || { echo "-n debe ser un número" >&2; exit 2; }
[[ $dias =~ ^[0-9]+$ ]] || { echo "-d debe ser un número" >&2; exit 2; }
if [[ $tipo != todos && " $TIPOS " != *" $tipo "* ]]; then
    echo "Tipo de reporte desconocido: $tipo" >&2
    echo "Disponibles: $TIPOS todos" >&2
    exit 2
fi
[[ -s $INDICE ]] || { echo "No hay índice. Primero indexa un directorio (ordinario.sh -i DIR)." >&2; exit 1; }

meta() { sed -n "s/^$1=//p" "$META" 2>/dev/null; }

# Desfase horario en segundos ("-0600" -> -21600) para que awk calcule fechas locales.
z=$(date +%z); signo=${z:0:1}; hh=${z:1:2}; mm=${z:3:2}
tz=$(( 10#$hh * 3600 + 10#$mm * 60 ))
[[ $signo == - ]] && tz=$(( -tz ))

AWK_VARS=(-v formato="$formato" -v top="$top" -v dias="$dias" -v ahora="$(date +%s)" -v tz="$tz"
          -v raiz="$(meta raiz)" -v errores="$(meta errores)" -v omitidos="$(meta omitidos)"
          -v fecha_indice="$(meta fecha)")

ejecutar() {   # $1 = tipo de reporte
    local t=$1
    case $t in
        grandes)
            sort -t$'\t' -k4,4nr "$INDICE" | awk "${AWK_VARS[@]}" -v reporte=grandes -f "$LIB/reportes.awk" ;;
        duplicados)
            # 1) awk agrupa por tamaño: solo hay candidatos si dos archivos pesan lo mismo.
            # 2) md5sum solo de los candidatos, en paralelo.
            # 3) awk agrupa por hash y calcula el espacio desperdiciado.
            awk -F'\t' '$4 > 0 { n[$4]++; r[NR] = $1; t[NR] = $4 }
                        END { for (i = 1; i <= NR; i++) if (n[t[i]] > 1) print r[i] }' "$INDICE" |
                tr '\n' '\0' |      # (mawk no imprime \0; el índice no tiene \n en rutas)
                xargs -0 -r -n 50 -P "$(nproc 2>/dev/null || echo 2)" md5sum -- 2>/dev/null |
                awk -F'\t' 'NR == FNR { tam[$1] = $4; next }
                            { l = $0; sub(/^\\/, "", l); h = substr(l, 1, 32); r = substr(l, 35)
                              print h "\t" tam[r] "\t" r }' "$INDICE" - |
                sort -t$'\t' -k1,1 -k3,3 |
                awk "${AWK_VARS[@]}" -v reporte=duplicados -f "$LIB/reportes.awk" ;;
        *)
            awk "${AWK_VARS[@]}" -v reporte="$t" -f "$LIB/reportes.awk" "$INDICE" ;;
    esac
}

generar() {
    [[ $formato == html ]] && awk "${AWK_VARS[@]}" -v reporte=html_inicio -f "$LIB/reportes.awk" </dev/null
    if [[ $tipo == todos ]]; then
        local primero=1
        for t in $TIPOS; do
            [[ $formato == csv && $primero == 0 ]] && echo     # línea en blanco entre secciones
            [[ $formato == csv ]] && echo "# $t"
            ejecutar "$t"
            primero=0
        done
    else
        ejecutar "$tipo"
    fi
    [[ $formato == html ]] && awk -v reporte=html_fin -f "$LIB/reportes.awk" </dev/null
    return 0
}

if [[ -z $salida && $formato != texto ]]; then
    mkdir -p "$REPORTES" && REPORTES="$(cd "$REPORTES" && pwd)"
    salida="$REPORTES/${tipo}_$(date +%Y%m%d_%H%M%S).$formato"
fi

if [[ -z $salida || $salida == - ]]; then
    generar
else
    generar > "$salida" && echo "Reporte guardado en: $salida"
fi
