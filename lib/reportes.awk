# reportes.awk — estadísticas sobre datos/indice.tsv
#
# Columnas de entrada: ruta nombre extension tamaño fecha propietario permisos mime
#
# Variables (-v):
#   reporte   resumen | grandes | extensiones | categorias | tamanos | fechas |
#             antiguos | directorios | propietarios | sospechosos | duplicados |
#             html_inicio | html_fin
#   formato   texto (defecto) | csv | html
#   top       cuántas filas mostrar en los "top" (defecto 10)
#   dias      antigüedad para el reporte "antiguos" (defecto 365)
#   ahora     epoch actual (lo pasa reportes.sh)
#   tz        desfase de la zona horaria en segundos (lo pasa reportes.sh)
#   raiz, errores, omitidos, fecha_indice   datos de datos/indice.meta
#
# Para "grandes" la entrada llega ya ordenada por tamaño (sort -k4 -nr).
# Para "duplicados" la entrada es:  md5 TAB tamaño TAB ruta  (ordenada por md5).
#
# Solo usa awk POSIX (sin asort, strftime ni gensub): funciona con gawk y mawk.

BEGIN {
    FS = "\t"
    if (formato == "") formato = "texto"
    if (top == "")     top = 10
    if (dias == "")    dias = 365
    if (ahora == "")   ahora = 0
    tz += 0
    split("enero febrero marzo abril mayo junio julio agosto septiembre octubre noviembre diciembre", MES, " ")
    modo_bytes = (length("á") == 2)    # mawk / locale C cuentan bytes, no caracteres

    # Grupos lógicos de extensiones (los mismos que usa taxonomia.pl).
    grupo("Documentos",  "pdf doc docx odt txt md markdown rst rtf tex xls xlsx ods csv tsv ppt pptx odp epub html htm")
    grupo("Imágenes",    "jpg jpeg png gif bmp svg webp tiff tif ico heic raw psd xcf")
    grupo("Código",      "c h cpp hpp cc java py rb pl pm js ts go rs php lua sql r sh bash zsh awk css json xml yml yaml ini conf cfg ipynb")
    grupo("Audio/Video", "mp3 wav flac ogg m4a aac opus mp4 mkv avi mov wmv webm flv mpg mpeg")
    grupo("Comprimidos", "zip rar 7z tar gz tgz bz2 xz zst tar.gz tar.bz2 tar.xz tar.zst iso deb rpm")

    if (reporte == "html_inicio") { html_inicio(); exit }
    if (reporte == "html_fin")    { print "<footer>Generado por ordinario.sh</footer>\n</body></html>"; exit }
}

function grupo(nombre, lista,    n, i, e) {
    n = split(lista, e, " ")
    for (i = 1; i <= n; i++) CAT[e[i]] = nombre
}
function categoria(ext) { return (ext in CAT) ? CAT[ext] : "Otros" }

# ------------------------------------------------------------------ utilidades
function humano(b,    u, i) {
    split("B KB MB GB TB", u, " ")
    i = 1
    while (b >= 1024 && i < 5) { b /= 1024; i++ }
    return (i == 1) ? sprintf("%d B", b) : sprintf("%.1f %s", b, u[i])
}
function pct(a, b) { return (b > 0) ? 100 * a / b : 0 }

# epoch -> AAAA-MM-DD (algoritmo "days from civil" de H. Hinnant, sin strftime)
function civil(e,    z, era, doe, yoe, doy, mp, d, m, y) {
    z = int((e + tz) / 86400); if (e + tz < 0 && (e + tz) % 86400) z--
    z += 719468
    era = int((z >= 0 ? z : z - 146096) / 146097)
    doe = z - era * 146097
    yoe = int((doe - int(doe / 1460) + int(doe / 36524) - int(doe / 146096)) / 365)
    y = yoe + era * 400
    doy = doe - (365 * yoe + int(yoe / 4) - int(yoe / 100))
    mp = int((5 * doy + 2) / 153)
    d = doy - int((153 * mp + 2) / 5) + 1
    m = mp + (mp < 10 ? 3 : -9)
    if (m <= 2) y++
    CIV_Y = y; CIV_M = m; CIV_D = d
    return sprintf("%04d-%02d-%02d", y, m, d)
}

function ancho(s,    t) {
    if (!modo_bytes) return length(s)
    t = s
    return length(s) - gsub(/[\200-\277]/, "", t)   # no contar bytes de continuación UTF-8
}
function rellenar(s, w, der,    n) {
    n = w - ancho(s); if (n < 0) n = 0
    return der ? sprintf("%" n "s", "") s : s sprintf("%" n "s", "")
}
function barra(p,    n, s, i) {
    n = int(p / 5 + 0.5); s = ""
    for (i = 0; i < 20; i++) s = s (i < n ? "█" : "░")
    return s
}
function csv_campo(s) {
    if (s ~ /[",\n]/) { gsub(/"/, "\"\"", s); return "\"" s "\"" }
    return s
}
function html_esc(s) {
    gsub(/&/, "\\&amp;", s); gsub(/</, "\\&lt;", s); gsub(/>/, "\\&gt;", s)
    return s
}
function relativa(r) {
    if (raiz != "" && index(r, raiz "/") == 1) return substr(r, length(raiz) + 2)
    return r
}

# Ordena las claves de un arreglo por su valor (descendente) -> ORD[1..n]
function ordenar_por_valor(arr, desc,    k, n, i, j, t) {
    n = 0
    for (k in arr) ORD[++n] = k
    for (i = 2; i <= n; i++) {          # inserción: n es pequeño (extensiones, meses...)
        t = ORD[i]; j = i - 1
        while (j > 0 && (desc ? arr[ORD[j]] < arr[t] : arr[ORD[j]] > arr[t])) { ORD[j + 1] = ORD[j]; j-- }
        ORD[j + 1] = t
    }
    return n
}
function ordenar_por_clave(arr,    k, n, i, j, t) {
    n = 0
    for (k in arr) ORD[++n] = k
    for (i = 2; i <= n; i++) {
        t = ORD[i]; j = i - 1
        while (j > 0 && ORD[j] > t) { ORD[j + 1] = ORD[j]; j-- }
        ORD[j + 1] = t
    }
    return n
}

# ----------------------------------------------------- tabla genérica de salida
# Cada reporte llena: TIT, NCOL, CAB[j], DER[j] (alinear a la derecha),
# NFIL, F[i,j], y opcionalmente BAR[i] (porcentaje para la barra) y NOTA.
function tabla(    i, j, w, linea, sep) {
    if (formato == "csv") {
        linea = ""
        for (j = 1; j <= NCOL; j++) linea = linea (j > 1 ? "," : "") csv_campo(CAB[j])
        print linea
        for (i = 1; i <= NFIL; i++) {
            linea = ""
            for (j = 1; j <= NCOL; j++) linea = linea (j > 1 ? "," : "") csv_campo(F[i, j])
            print linea
        }
        return
    }
    if (formato == "html") {
        print "<section>\n<h2>" html_esc(TIT) "</h2>"
        if (NOTA != "") print "<p class=\"nota\">" html_esc(NOTA) "</p>"
        print "<table>\n<tr>"
        for (j = 1; j <= NCOL; j++) printf "<th>%s</th>", html_esc(CAB[j])
        if (CON_BARRA) printf "<th>%%</th>"
        print "</tr>"
        for (i = 1; i <= NFIL; i++) {
            printf "<tr>"
            for (j = 1; j <= NCOL; j++)
                printf "<td%s>%s</td>", (DER[j] ? " class=\"num\"" : ""), html_esc(F[i, j])
            if (CON_BARRA)
                printf "<td class=\"barra\"><div style=\"width:%.1f%%\"></div><span>%.1f%%</span></td>", BAR[i] * 0.7, BAR[i]
            print "</tr>"
        }
        if (NFIL == 0) printf "<tr><td colspan=\"%d\">(sin resultados)</td></tr>\n", NCOL + CON_BARRA
        print "</table>\n</section>"
        return
    }
    # texto
    for (j = 1; j <= NCOL; j++) {
        W[j] = ancho(CAB[j])
        for (i = 1; i <= NFIL; i++) if (ancho(F[i, j]) > W[j]) W[j] = ancho(F[i, j])
    }
    print ""
    print "== " TIT " =="
    if (NOTA != "") print NOTA
    linea = ""; sep = ""
    for (j = 1; j <= NCOL; j++) {
        linea = linea (j > 1 ? "  " : "") rellenar(CAB[j], (j < NCOL || CON_BARRA) ? W[j] : 0, DER[j])
        sep = sep (j > 1 ? "  " : "") rellenar("", W[j], 0)
    }
    gsub(/ /, "-", sep)
    print linea
    print sep
    for (i = 1; i <= NFIL; i++) {
        linea = ""
        for (j = 1; j <= NCOL; j++)
            linea = linea (j > 1 ? "  " : "") rellenar(F[i, j], (j < NCOL || CON_BARRA) ? W[j] : 0, DER[j])
        if (CON_BARRA) linea = linea "  " barra(BAR[i]) sprintf(" %5.1f%%", BAR[i])
        print linea
    }
    if (NFIL == 0) print "(sin resultados)"
}
function cab(lista, alin,    n, j, a) {
    NCOL = split(lista, CAB, "|")
    split(alin, a, "")
    for (j = 1; j <= NCOL; j++) DER[j] = (a[j] == "d")
}
function fila(lista,    n, j, v) {
    NFIL++
    n = split(lista, v, "\034")
    for (j = 1; j <= n; j++) F[NFIL, j] = v[j]
}

function html_inicio() {
    print "<!DOCTYPE html>\n<html lang=\"es\"><head><meta charset=\"utf-8\">"
    print "<title>Reporte de indexación</title>\n<style>"
    print "body{font-family:system-ui,sans-serif;max-width:980px;margin:2em auto;padding:0 1em;color:#222}"
    print "h1{border-bottom:3px solid #2b6cb0;padding-bottom:.3em}h2{color:#2b6cb0;margin-top:1.8em}"
    print "table{border-collapse:collapse;width:100%;font-size:.92em}"
    print "th,td{border:1px solid #ccc;padding:.35em .6em;text-align:left;vertical-align:top}"
    print "th{background:#edf2f7}tr:nth-child(even) td{background:#f9fafb}td.num{text-align:right;white-space:nowrap}"
    print "td.barra{width:180px;position:relative}td.barra div{background:#90cdf4;height:1.1em}"
    print "td.barra span{position:absolute;right:.5em;top:.35em;font-size:.85em}"
    print ".nota{color:#555}footer{margin-top:3em;color:#888;font-size:.85em}"
    print "@media print{td.barra div{-webkit-print-color-adjust:exact;print-color-adjust:exact}}"
    print "</style></head><body>"
    print "<h1>Reporte del motor de búsqueda e indexación</h1>"
    printf "<p>Directorio: <code>%s</code><br>Generado: %s</p>\n", html_esc(raiz), civil(ahora)
}

# ------------------------------------------------------------- lectura de datos
reporte == "duplicados" {
    md5 = $1; tam = $2 + 0
    if (md5 != md5_ant) { ng++; GRP_MD5[ng] = md5; GRP_TAM[ng] = tam; GRP_N[ng] = 0 }
    GRP_N[ng]++; GRP_RUTA[ng, GRP_N[ng]] = $3
    md5_ant = md5
    next
}
reporte == "grandes" {
    if (++n <= top + 0) G[n] = $0
    total += $4
    next
}
{
    n++
    tam = $4 + 0; fecha = $5 + 0; ext = $3
    total += tam
    cnt_ext[ext]++;   b_ext[ext] += tam
    c = categoria(ext); cnt_cat[c]++; b_cat[c] += tam
    cnt_prop[$6]++;   b_prop[$6] += tam

    if (tam < 10240)            r = 1
    else if (tam < 1048576)     r = 2
    else if (tam < 104857600)   r = 3
    else if (tam < 1073741824)  r = 4
    else                        r = 5
    cnt_rango[r]++; b_rango[r] += tam

    civil(fecha); ym = sprintf("%04d-%02d", CIV_Y, CIV_M)
    cnt_mes[ym]++; b_mes[ym] += tam

    if (n == 1 || tam > mayor_t)   { mayor_t = tam; mayor_r = $1 }
    if (n == 1 || fecha < viejo_f) { viejo_f = fecha; viejo_r = $1 }
    if (n == 1 || fecha > nuevo_f) { nuevo_f = fecha; nuevo_r = $1 }

    if (reporte == "antiguos" && ahora - fecha > dias * 86400) {
        na++; ANT_F[na] = fecha; ANT_T[na] = tam; ANT_R[na] = $1; b_ant += tam
    }
    if (reporte == "directorios") {
        d = relativa($1)
        while (sub(/\/[^\/]*$/, "", d)) b_dir[d] += tam   # acumula en cada ancestro
    }
    if (reporte == "sospechosos") sospechoso($1, ext, $8, tam)
}

# Extensión que no corresponde con el tipo real que detectó `file`.
function sospechoso(ruta, ext, mime, tam,    esperado, real) {
    if (mime == "" || mime == "-" || mime == "application/octet-stream" || mime == "inode/x-empty") return
    esperado = categoria(ext)
    if (mime ~ /^image\//)                       real = "Imágenes"
    else if (mime ~ /^(audio|video)\//)          real = "Audio/Video"
    else if (mime == "application/pdf")          real = "Documentos"
    else if (mime ~ /(zip|gzip|x-tar|x-xz|x-7z|x-rar|x-bzip2|zstd)$/) real = "Comprimidos"
    else if (mime ~ /^text\//)                   real = "texto"
    else return
    if (real == "texto" && (esperado == "Documentos" || esperado == "Código" || esperado == "Otros")) return
    if (real == esperado) return
    if (esperado == "Documentos" && real == "Comprimidos" && ext ~ /^(docx|xlsx|pptx|odt|ods|odp|epub)$/) return
    ns++; SOS[ns] = relativa(ruta) "\034" ext "\034" esperado "\034" mime
}

# ------------------------------------------------------------------- reportes
END {
    if (reporte == "html_inicio" || reporte == "html_fin") exit
    S = "\034"

    if (reporte == "resumen") {
        TIT = "Resumen general"
        cab("Concepto|Valor", "ii")
        fila("Directorio indexado" S raiz)
        fila("Fecha del índice" S (fecha_indice ? civil(fecha_indice) : "-"))
        fila("Archivos" S n)
        fila("Espacio total" S humano(total) " (" total " bytes)")
        fila("Tamaño promedio" S humano(n ? total / n : 0))
        k = 0; for (e in cnt_ext) k++
        fila("Extensiones distintas" S k)
        if (n) {
            fila("Archivo más grande" S relativa(mayor_r) " (" humano(mayor_t) ")")
            fila("Modificado hace más tiempo" S relativa(viejo_r) " (" civil(viejo_f) ")")
            fila("Modificado más recientemente" S relativa(nuevo_r) " (" civil(nuevo_f) ")")
        }
        fila("Errores de acceso (permisos)" S (errores + 0))
        fila("Omitidos por nombre inválido" S (omitidos + 0))
    }
    else if (reporte == "grandes") {
        TIT = "Top " top " archivos más grandes"
        cab("#|Tamaño|% del total|Ruta", "ddd")
        for (i = 1; i <= n && i <= top + 0; i++) {
            split(G[i], cg, "\t")
            fila(i S humano(cg[4]) S sprintf("%.1f%%", pct(cg[4], total)) S relativa(cg[1]))
        }
    }
    else if (reporte == "extensiones" || reporte == "categorias" || reporte == "propietarios") {
        if (reporte == "extensiones")  { TIT = "Espacio por extensión";  cab("Extensión|Archivos|Tamaño", "idd"); m = ordenar_por_valor(b_ext, 1) }
        if (reporte == "categorias")   { TIT = "Espacio por categoría";  cab("Categoría|Archivos|Tamaño", "idd"); m = ordenar_por_valor(b_cat, 1) }
        if (reporte == "propietarios") { TIT = "Espacio por propietario"; cab("Propietario|Archivos|Tamaño", "idd"); m = ordenar_por_valor(b_prop, 1) }
        CON_BARRA = 1
        for (i = 1; i <= m; i++) {
            k = ORD[i]
            if (reporte == "extensiones")  { cn = cnt_ext[k];  bb = b_ext[k] }
            if (reporte == "categorias")   { cn = cnt_cat[k];  bb = b_cat[k] }
            if (reporte == "propietarios") { cn = cnt_prop[k]; bb = b_prop[k] }
            fila(k S cn S humano(bb)); BAR[NFIL] = pct(bb, total)
        }
    }
    else if (reporte == "tamanos") {
        TIT = "Distribución por rangos de tamaño"
        NOTA = "La barra muestra el porcentaje de archivos en cada rango."
        cab("Rango|Límite|Archivos|Espacio", "iidd"); CON_BARRA = 1
        split("Diminuto|Pequeño|Mediano|Grande|Enorme", RN, "|")
        split("< 10 KB|< 1 MB|< 100 MB|< 1 GB|>= 1 GB", RL, "|")
        for (r = 1; r <= 5; r++) {
            fila(RN[r] S RL[r] S (cnt_rango[r] + 0) S humano(b_rango[r] + 0))
            BAR[NFIL] = pct(cnt_rango[r], n)
        }
    }
    else if (reporte == "fechas") {
        TIT = "Actividad en el tiempo (archivos por fecha de modificación)"
        NOTA = "La barra muestra el porcentaje de archivos modificados en cada mes."
        cab("Año|Mes|Archivos|Espacio", "iidd"); CON_BARRA = 1
        m = ordenar_por_clave(cnt_mes)
        for (i = 1; i <= m; i++) {
            k = ORD[i]; split(k, pm, "-")
            fila(pm[1] S sprintf("%02d-%s", pm[2], MES[pm[2] + 0]) S cnt_mes[k] S humano(b_mes[k]))
            BAR[NFIL] = pct(cnt_mes[k], n)
        }
    }
    else if (reporte == "antiguos") {
        TIT = "Archivos sin modificar en más de " dias " días"
        NOTA = na " archivo(s), " humano(b_ant) " en total. Del más antiguo al más reciente."
        cab("Última modificación|Días|Tamaño|Ruta", "iddi")
        for (i = 2; i <= na; i++) {         # ordenar por fecha ascendente
            f = ANT_F[i]; t = ANT_T[i]; rr = ANT_R[i]; j = i - 1
            while (j > 0 && ANT_F[j] > f) { ANT_F[j+1] = ANT_F[j]; ANT_T[j+1] = ANT_T[j]; ANT_R[j+1] = ANT_R[j]; j-- }
            ANT_F[j+1] = f; ANT_T[j+1] = t; ANT_R[j+1] = rr
        }
        for (i = 1; i <= na; i++)
            fila(civil(ANT_F[i]) S int((ahora - ANT_F[i]) / 86400) S humano(ANT_T[i]) S relativa(ANT_R[i]))
    }
    else if (reporte == "directorios") {
        TIT = "Top " top " directorios más pesados"
        NOTA = "Incluye el contenido de sus subdirectorios."
        cab("Directorio|Tamaño", "id"); CON_BARRA = 1
        m = ordenar_por_valor(b_dir, 1)
        for (i = 1; i <= m && i <= top + 0; i++) {
            fila(ORD[i] "/" S humano(b_dir[ORD[i]])); BAR[NFIL] = pct(b_dir[ORD[i]], total)
        }
    }
    else if (reporte == "sospechosos") {
        TIT = "Archivos con extensión sospechosa"
        NOTA = "La extensión no coincide con el tipo real detectado por 'file --mime-type'."
        cab("Ruta|Extensión|Se esperaba|Tipo real", "iiii")
        for (i = 1; i <= ns; i++) fila(SOS[i])
    }
    else if (reporte == "duplicados") {
        TIT = "Archivos duplicados (mismo contenido, md5)"
        for (g = 1; g <= ng; g++) {
            if (GRP_N[g] < 2) continue
            grupos++; desperdicio += (GRP_N[g] - 1) * GRP_TAM[g]
            for (k = 1; k <= GRP_N[g]; k++)
                fila(grupos S (k == 1 ? humano(GRP_TAM[g]) : "") S (k == 1 ? substr(GRP_MD5[g], 1, 12) : "") S relativa(GRP_RUTA[g, k]))
        }
        NOTA = (grupos + 0) " grupo(s) de duplicados. Espacio desperdiciado: " humano(desperdicio + 0) "."
        cab("Grupo|Tamaño|md5|Ruta", "ddii")
    }
    else {
        print "Reporte desconocido: " reporte > "/dev/stderr"
        exit 2
    }
    tabla()
}
