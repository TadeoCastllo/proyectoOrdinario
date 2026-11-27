#!/usr/bin/env bash
# ordinario.sh — Motor de Búsqueda e Indexación de Documentos
#
# Sin argumentos abre el menú interactivo. Con flags se usa directo:
#
#   ordinario.sh -i DIR [-p N] [-e PATRON] [-n] [-M] [-C]   indexar
#   ordinario.sh -r TIPO [-f texto|csv|html] [-n N] [-d DIAS] [-o ARCHIVO]
#   ordinario.sh -b "CONSULTA" [--ext pdf,txt] [--min 10K] [--desde AAAA-MM-DD] ...
#   ordinario.sh -t CRITERIO [--modo vista|real] [--simular] [--arbol]
#   ordinario.sh -t deshacer                                 revertir "modo real"
#   ordinario.sh -g                                          interfaz gráfica
#   ordinario.sh -h                                          esta ayuda
#
# Ejemplos:
#   ./ordinario.sh -i ~/Documentos -p 5 -e build
#   ./ordinario.sh -b "redes tcp" --ext pdf,txt --min 10K --desde 2026-01-01 --orden tamaño
#   ./ordinario.sh -r todos -f html
#   ./ordinario.sh -t fecha
#
# Para el detalle de cada opción: ordinario.sh -i -h | -r -h | -b -h | -t -h

BASE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
LIB="$BASE/lib"
export DATOS="${DATOS:-$BASE/datos}"
export REPORTES="${REPORTES:-$BASE/reportes}"
mkdir -p "$DATOS" "$REPORTES"

if [[ -t 1 ]] && command -v tput >/dev/null && [[ $(tput colors 2>/dev/null || echo 0) -ge 8 ]]; then
    N=$(tput bold); AZ=$(tput setaf 4); VE=$(tput setaf 2); AM=$(tput setaf 3); RO=$(tput setaf 1); R=$(tput sgr0)
else
    N=""; AZ=""; VE=""; AM=""; RO=""; R=""
fi

ayuda() { awk 'NR > 1 && /^#/ { sub(/^# ?/, ""); print; next } NR > 1 { exit }' "$0"; }
error() { echo "${RO}Error:${R} $*" >&2; }
meta()  { sed -n "s/^$1=//p" "$DATOS/indice.meta" 2>/dev/null; }

# getopts se detiene en el primer argumento que no es opción; este ayudante
# mueve el argumento posicional (DIR o TIPO) al final para que el orden no
# importe:  "-i pruebas -n"  ==  "-i -n pruebas".
reordenar() {   # $1 = opciones que llevan valor (ej. "pe"), resto = argumentos
    local con_valor=$1; shift
    local ops=() pos=()
    while (( $# )); do
        if [[ $1 == -[a-zA-Z] ]]; then
            ops+=("$1")
            if [[ $con_valor == *"${1:1}"* && $# -gt 1 ]]; then ops+=("$2"); shift; fi
        else
            pos+=("$1")
        fi
        shift
    done
    ARGS=("${ops[@]}" "${pos[@]}")
}

dependencias() {
    local falta=0
    for c in find awk perl sort xargs md5sum; do
        command -v "$c" >/dev/null || { error "falta el comando '$c'"; falta=1; }
    done
    command -v file      >/dev/null || echo "${AM}Aviso:${R} sin 'file' no se detecta el tipo MIME real (usa -M)." >&2
    command -v pdftotext >/dev/null || echo "${AM}Aviso:${R} sin 'pdftotext' (poppler-utils) no se indexa el contenido de los PDF." >&2
    return $falta
}

abrir_gui() {
    if ! perl -MTk -e 1 2>/dev/null; then
        error "Perl/Tk no está instalado."
        echo "  Fedora/Nobara:  sudo dnf install perl-Tk"
        echo "  Debian/Ubuntu:  sudo apt install perl-tk"
        return 1
    fi
    if [[ -z ${DISPLAY:-}${WAYLAND_DISPLAY:-} ]]; then
        error "No hay entorno gráfico (DISPLAY vacío)."
        return 1
    fi
    perl "$LIB/gui.pl" &
    echo "Interfaz gráfica abierta (PID $!)."
}

# --------------------------------------------------------------------- menú
pausa() { echo; read -rp "Presiona Enter para continuar..." _; }
preguntar() {   # $1 = texto, $2 = valor por defecto -> RESP
    local def=${2:-}
    if [[ -n $def ]]; then read -erp "$1 [$def]: " RESP; RESP=${RESP:-$def}
    else read -erp "$1: " RESP; fi
}
si() { [[ ${1,,} == s* ]]; }

menu_indexar() {
    preguntar "Directorio a indexar" "$(meta raiz || pwd)"; local dir=${RESP/#\~/$HOME}
    [[ -d $dir ]] || { error "no existe el directorio: $dir"; return; }
    preguntar "Profundidad máxima (vacío = sin límite)" ""; local p=$RESP
    preguntar "Excluir otras carpetas (separadas por espacio)" ""; local ex=$RESP
    preguntar "¿Reindexado incremental? (s/n)" "n"; local inc=$RESP
    local args=()
    [[ -n $p ]] && args+=(-p "$p")
    for e in $ex; do args+=(-e "$e"); done
    si "$inc" && args+=(-n)
    "$LIB/indexar.sh" "${args[@]}" "$dir"
}

menu_buscar() {
    [[ -s $DATOS/indice.tsv ]] || { error "primero indexa un directorio"; return; }
    echo "Operadores: palabra1 palabra2 (AND), OR, -excluir, prefijo*"
    preguntar "Consulta (vacío = solo filtros)" ""; local q=$RESP
    local args=()
    preguntar "¿Agregar filtros? (s/n)" "n"
    if si "$RESP"; then
        preguntar "Extensiones (ej. pdf,txt)" "";           [[ -n $RESP ]] && args+=(--ext "$RESP")
        preguntar "Tamaño mínimo (ej. 10K, 1M)" "";         [[ -n $RESP ]] && args+=(--min "$RESP")
        preguntar "Tamaño máximo" "";                       [[ -n $RESP ]] && args+=(--max "$RESP")
        preguntar "Modificado desde (AAAA-MM-DD)" "";       [[ -n $RESP ]] && args+=(--desde "$RESP")
        preguntar "Modificado hasta (AAAA-MM-DD)" "";       [[ -n $RESP ]] && args+=(--hasta "$RESP")
        preguntar "Ordenar por (relevancia/tamaño/fecha/nombre)" "relevancia"; args+=(--orden "$RESP")
    fi
    echo
    local palabras=(); read -ra palabras <<< "$q"     # separa sin expandir comodines (red*)
    perl "$LIB/buscar.pl" "${args[@]}" -- "${palabras[@]}"
}

menu_reportes() {
    [[ -s $DATOS/indice.tsv ]] || { error "primero indexa un directorio"; return; }
    local tipos=(resumen grandes extensiones categorias tamanos fechas antiguos directorios propietarios sospechosos duplicados todos)
    local i
    for i in "${!tipos[@]}"; do printf "  %2d) %s\n" $((i + 1)) "${tipos[$i]}"; done
    preguntar "Reporte" "1"
    [[ $RESP =~ ^[0-9]+$ ]] && (( RESP >= 1 && RESP <= ${#tipos[@]} )) || { error "opción inválida"; return; }
    local t=${tipos[$((RESP - 1))]} args=()
    preguntar "Formato (texto/csv/html)" "texto"; args+=(-f "$RESP")
    case $t in
        grandes|directorios) preguntar "¿Cuántos? (top N)" "10"; args+=(-n "$RESP") ;;
        antiguos) preguntar "Sin modificar en más de N días" "365"; args+=(-d "$RESP") ;;
    esac
    "$LIB/reportes.sh" "${args[@]}" "$t" | ${PAGER_CMD:-cat}
}

menu_taxonomia() {
    [[ -s $DATOS/indice.tsv ]] || { error "primero indexa un directorio"; return; }
    echo "  1) extension   2) fecha   3) tamano   4) nombre   5) deshacer última organización real"
    preguntar "Criterio" "1"
    local criterios=(extension fecha tamano nombre)
    if [[ $RESP == 5 ]]; then
        perl "$LIB/taxonomia.pl" --deshacer --simular || return
        preguntar "¿Restaurar estos archivos? (s/n)" "n"
        si "$RESP" && perl "$LIB/taxonomia.pl" --deshacer
        return
    fi
    [[ $RESP =~ ^[1-4]$ ]] || { error "opción inválida"; return; }
    local c=${criterios[$((RESP - 1))]}
    perl "$LIB/taxonomia.pl" --criterio "$c" --arbol | head -40
    echo "  1) Vista virtual con enlaces simbólicos (seguro)   2) Mover los archivos (real)"
    preguntar "Modo" "1"
    if [[ $RESP == 2 ]]; then
        perl "$LIB/taxonomia.pl" --criterio "$c" --modo real --simular | tail -15
        echo "${AM}${N}Atención:${R} esto MUEVE los archivos originales (se guarda un log para deshacer)."
        preguntar "¿Continuar? (s/n)" "n"
        si "$RESP" && perl "$LIB/taxonomia.pl" --criterio "$c" --modo real
    else
        preguntar "Carpeta de la vista" "$BASE/vista"
        perl "$LIB/taxonomia.pl" --criterio "$c" --destino "$RESP"
    fi
}

menu() {
    dependencias || exit 1
    while true; do
        clear 2>/dev/null
        echo "${N}${AZ}=== Motor de Búsqueda e Indexación ===${R}"
        if [[ -s $DATOS/indice.tsv ]]; then
            echo "Índice: $(meta raiz) (${VE}$(meta archivos) archivos${R}, $(date -d "@$(meta fecha)" '+%Y-%m-%d %H:%M' 2>/dev/null))"
        else
            echo "${AM}Todavía no hay índice: empieza por la opción 1.${R}"
        fi
        echo
        echo "1) Indexar directorio"
        echo "2) Buscar documentos"
        echo "3) Reportes y estadísticas"
        echo "4) Organizar por taxonomía"
        echo "5) Abrir interfaz gráfica"
        echo "6) Salir"
        echo
        read -rp "Opción: " op || exit 0
        echo
        case $op in
            1) menu_indexar;  pausa ;;
            2) menu_buscar;   pausa ;;
            3) menu_reportes; pausa ;;
            4) menu_taxonomia; pausa ;;
            5) abrir_gui;     pausa ;;
            6|q|Q) echo "¡Hasta luego!"; exit 0 ;;
            *) error "opción inválida"; sleep 1 ;;
        esac
    done
}

# ----------------------------------------------------------------- CLI
(( $# )) || menu

accion=$1; shift
case $accion in
    -i) dependencias || exit 1
        reordenar "pe" "$@"; exec "$LIB/indexar.sh" "${ARGS[@]}" ;;
    -r) reordenar "fndo" "$@"; exec "$LIB/reportes.sh" "${ARGS[@]}" ;;
    -b) exec perl "$LIB/buscar.pl" "$@" ;;
    -t) if [[ ${1:-} == deshacer ]]; then shift; exec perl "$LIB/taxonomia.pl" --deshacer "$@"; fi
        if [[ -n ${1:-} && $1 != -* ]]; then c=$1; shift; exec perl "$LIB/taxonomia.pl" --criterio "$c" "$@"; fi
        exec perl "$LIB/taxonomia.pl" "$@" ;;
    -g) abrir_gui ;;
    -h|--help|--ayuda) ayuda ;;
    *) error "opción desconocida: $accion"; echo; ayuda; exit 2 ;;
esac
