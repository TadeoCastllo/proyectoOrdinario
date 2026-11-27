#!/usr/bin/env bash
# probar.sh — pruebas automáticas de punta a punta.
# Genera el árbol de prueba en un directorio temporal y verifica cada módulo.
# No toca datos/, reportes/ ni vista/ del proyecto.
#
# Uso: ./probar.sh
BASE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TMP=$(mktemp -d "${TMPDIR:-/tmp}/probar.XXXXXX")
trap 'chmod -R u+rwx "$TMP" 2>/dev/null; rm -rf "$TMP"' EXIT
export DATOS="$TMP/datos" REPORTES="$TMP/reportes"
O="$BASE/ordinario.sh"
ok=0; fallas=0

prueba() {   # $1 = descripción, resto = comando que debe tener éxito
    local d=$1; shift
    if "$@" >/dev/null 2>&1; then echo "  ok    $d"; ok=$((ok + 1))
    else echo "  FALLA $d"; fallas=$((fallas + 1)); fi
}
contiene() { grep -q -- "$2" <<< "$1"; }

echo "Generando árbol de prueba..."
"$BASE/generar_pruebas.sh" "$TMP/arbol" >/dev/null || exit 1
R="$TMP/arbol"

echo "Indexación"
"$O" -i "$R" >/dev/null 2>&1
prueba "se crea el índice"                       test -s "$DATOS/indice.tsv"
prueba "excluye .git y node_modules"             bash -c "! grep -qE '/(\.git|node_modules)/' '$DATOS/indice.tsv'"
prueba "registra 7 columnas + MIME"              bash -c "awk -F'\t' 'NF != 8 { exit 1 }' '$DATOS/indice.tsv'"
prueba "extensión compuesta tar.gz"              grep -q $'\ttar.gz\t' "$DATOS/indice.tsv"
prueba "MIME de nombre con acento"               bash -c "grep 'canción.txt' '$DATOS/indice.tsv' | grep -q text/plain"
prueba "índice invertido incluye el PDF"         grep -q $'^indexacion\t.*manual.pdf' "$DATOS/palabras.tsv"
"$O" -i "$R" -p 2 >/dev/null 2>&1
prueba "-p limita la profundidad"                bash -c "! grep -q profundo.txt '$DATOS/indice.tsv'"
"$O" -i "$R" >/dev/null 2>&1
echo "nuevo documento sobre criptografía" > "$R/documentos/nuevo.txt"
inc=$("$O" -i "$R" -n 2>&1)
prueba "incremental procesa solo lo nuevo"       contiene "$inc" "1 documento(s) leído(s)"

echo "Búsqueda"
r=$("$O" -b "redes tcp" --formato tsv)
prueba "AND encuentra redes_tcp.txt"             contiene "$r" "redes_tcp.txt"
prueba "AND no devuelve servidor.c"              bash -c "! grep -q servidor.c <<< '$r'"
r=$("$O" -b "tcp -udp" --formato tsv)
prueba "exclusión: solo servidor.c"              test "$(wc -l <<< "$r")" -eq 1 -a -n "$(grep servidor.c <<< "$r")"
r=$("$O" -b "tcp OR criptografia" --formato tsv)
prueba "OR une resultados"                       contiene "$r" "nuevo.txt"
prueba "acentos: 'Canción' = 'cancion'"          contiene "$("$O" -b Canción --formato tsv)" "canción.txt"
prueba "prefijo red*"                            contiene "$("$O" -b 'red*' --formato tsv)" "calificaciones.csv"
r=$("$O" -b --ext jpg --min 1M --formato tsv)
prueba "filtros --ext y --min"                   test "$(wc -l <<< "$r")" -eq 2
r=$("$O" -b --desde 2026-01-01 --hasta 2026-01-31 --formato tsv)
prueba "filtro de fechas"                        test "$(wc -l <<< "$r")" -eq 2

echo "Reportes"
prueba "resumen"                                 bash -c "'$O' -r resumen | grep -q 'Espacio total'"
prueba "duplicados encuentra 3 grupos"           bash -c "'$O' -r duplicados | grep -q '^3 grupo'"
prueba "detecta falsa.png"                       bash -c "'$O' -r sospechosos | grep -q falsa.png"
prueba "rangos: 1 archivo Enorme"                bash -c "'$O' -r tamanos | grep -Eq 'Enorme +>= 1 GB +1 '"
prueba "CSV"                                     bash -c "'$O' -r extensiones -f csv -o - | head -1 | grep -q '^Extensión,Archivos,Tamaño$'"
prueba "HTML de todos los reportes"              bash -c "'$O' -r todos -f html -o '$TMP/r.html' && grep -c '<section>' '$TMP/r.html' | grep -q '^11$'"
for a in mawk gawk; do
    command -v $a >/dev/null || continue
    mkdir -p "$TMP/bin_$a"; ln -sf "$(command -v $a)" "$TMP/bin_$a/awk"
    prueba "reportes con $a"                     bash -c "PATH='$TMP/bin_$a':\$PATH '$O' -r todos >/dev/null 2>'$TMP/err' && ! test -s '$TMP/err'"
done

echo "Taxonomía"
prueba "vista virtual por extensión"             "$O" -t extension --destino "$TMP/vista"
prueba "la vista contiene enlaces"               test -L "$TMP/vista/Documentos/redes_tcp.txt"
prueba "colisión de nombres -> 'panorama (2)'"   test -L "$TMP/vista/Imágenes/panorama (2).jpg"
prueba "rehacer la vista con otro criterio"      "$O" -t fecha --destino "$TMP/vista"
prueba "no pisa una carpeta ajena"               bash -c "! '$O' -t fecha --destino '$R/documentos'"
antes=$(cd "$R" && find . -type f | sort | md5sum)
prueba "organizar real (simulación no mueve)"    bash -c "'$O' -t tamano --modo real --simular && test -f '$R/documentos/redes_tcp.txt'"
prueba "organizar real mueve"                    bash -c "'$O' -t tamano --modo real && test -f '$R/Diminuto/redes_tcp.txt'"
prueba "deshacer restaura"                       "$O" -t deshacer
prueba "árbol idéntico al original"              test "$(cd "$R" && find . -type f | sort | md5sum)" == "$antes"

echo
echo "Resultado: $ok correctas, $fallas fallidas"
exit $(( fallas > 0 ))
