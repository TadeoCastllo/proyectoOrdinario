#!/usr/bin/env bash
# generar_pruebas.sh — crea un árbol de prueba para la demostración.
#
# Incluye: varias extensiones, tamaños desde bytes hasta >100 MB (dispersos,
# no ocupan disco real), fechas de 2021 a 2026 (touch -d), nombres con
# espacios y acentos, duplicados, un archivo con extensión falsa, un PDF,
# carpetas .git/node_modules (para probar exclusiones) y una carpeta sin
# permisos (para probar el conteo de errores).
#
# Uso: generar_pruebas.sh [DESTINO]      (por defecto ./pruebas)
set -euo pipefail

DEST="${1:-$(dirname "$0")/pruebas}"
if [[ -e $DEST ]]; then
    chmod -R u+rwx "$DEST" 2>/dev/null || true
    rm -rf "$DEST"
fi
mkdir -p "$DEST"/{documentos/apuntes,codigo/.git,codigo/node_modules/lib,imagenes,multimedia,comprimidos,respaldos,privado,profundo/a/b/c/d}
cd "$DEST"

# --- Documentos de texto ----------------------------------------------------
cat > documentos/redes_tcp.txt <<'EOF'
Apuntes de Redes de Computadoras
El protocolo TCP garantiza la entrega ordenada de los segmentos.
TCP usa el saludo de tres vías (SYN, SYN-ACK, ACK) para establecer la conexión.
La ventana deslizante de TCP controla el flujo; la congestión se maneja con
slow start. UDP, en cambio, no garantiza la entrega. Las redes TCP/IP dominan
Internet. Capas: aplicación, transporte (TCP, UDP), red (IP) y enlace.
EOF

cat > documentos/apuntes/sistemas_operativos.md <<'EOF'
# Sistemas Operativos
## Procesos
Un proceso es un programa en ejecución. El planificador decide qué proceso
usa la CPU. Algoritmos: FIFO, SJF, Round Robin y prioridades.
## Memoria
La paginación divide la memoria en marcos. La memoria virtual permite
ejecutar procesos más grandes que la memoria física.
## Sistemas de archivos
Un sistema de archivos organiza los datos en directorios e inodos.
EOF

cat > "documentos/Informe Final (v2).txt" <<'EOF'
Informe final del proyecto de redes.
Se midió el rendimiento de TCP frente a UDP en una red local.
Conclusión: TCP es más confiable, UDP tiene menor latencia.
EOF

cat > documentos/canción.txt <<'EOF'
Canción de prueba con acentos: corazón, árbol, pingüino, niño, acción.
La normalización debe encontrar "cancion" y "corazon" sin acentos.
EOF

cat > documentos/apuntes/bases_de_datos.txt <<'EOF'
Bases de datos relacionales. SQL permite consultas sobre tablas.
Normalización: primera, segunda y tercera forma normal.
Los índices aceleran las búsquedas en una base de datos, igual que el índice
invertido de un motor de búsqueda acelera la búsqueda de palabras.
EOF

cat > documentos/notas.html <<'EOF'
<!DOCTYPE html>
<html><head><title>Notas de clase</title>
<style>body { color: red }</style></head>
<body><h1>Algoritmos de b&uacute;squeda</h1>
<p>La b&uacute;squeda binaria requiere un arreglo ordenado.</p>
<p>Un motor de búsqueda usa un índice invertido y ranking TF-IDF.</p>
</body></html>
EOF

printf 'nombre,materia,calificacion\nAna,Redes,9\nLuis,Sistemas,8\nSofía,Bases de datos,10\n' \
    > documentos/calificaciones.csv

cat > LEEME <<'EOF'
Archivo sin extensión: el índice usa `file` para descubrir que es texto.
Contiene la palabra taxonomía para probar la búsqueda por contenido.
EOF

# Un PDF mínimo pero válido (offsets del xref calculados con Perl).
perl -e '
  my $txt = "Manual de usuario del motor de busqueda. Indexacion de documentos PDF con pdftotext.";
  my $stream = "BT /F1 12 Tf 50 750 Td ($txt) Tj ET";
  my @obj = (
    "<< /Type /Catalog /Pages 2 0 R >>",
    "<< /Type /Pages /Kids [3 0 R] /Count 1 >>",
    "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Contents 4 0 R /Resources << /Font << /F1 5 0 R >> >> >>",
    "<< /Length " . length($stream) . " >>\nstream\n$stream\nendstream",
    "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>",
  );
  my $pdf = "%PDF-1.4\n"; my @off;
  for my $i (0..$#obj) { push @off, length $pdf; $pdf .= ($i+1) . " 0 obj\n$obj[$i]\nendobj\n" }
  my $xref = length $pdf;
  $pdf .= "xref\n0 " . (@obj+1) . "\n0000000000 65535 f \n";
  $pdf .= sprintf("%010d 00000 n \n", $_) for @off;
  $pdf .= "trailer\n<< /Size " . (@obj+1) . " /Root 1 0 R >>\nstartxref\n$xref\n%%EOF\n";
  print $pdf;
' > documentos/manual.pdf

# --- Código -------------------------------------------------------------------
cat > codigo/servidor.c <<'EOF'
#include <stdio.h>
#include <sys/socket.h>
/* Servidor TCP mínimo: socket, bind, listen, accept. */
int main(void) {
    int s = socket(AF_INET, SOCK_STREAM, 0);   /* SOCK_STREAM = TCP */
    printf("servidor tcp escuchando\n");
    return s < 0;
}
EOF
cat > codigo/analisis.py <<'EOF'
# Análisis de calificaciones con Python
import csv
with open("calificaciones.csv") as f:
    for fila in csv.DictReader(f):
        print(fila["nombre"], fila["calificacion"])
EOF
cat > codigo/respaldo.sh <<'EOF'
#!/bin/sh
# Script de respaldo: comprime el directorio de documentos
tar czf respaldo.tar.gz documentos/
EOF
echo '[core] repositoryformatversion = 0' > codigo/.git/config
echo 'module.exports = {}  // no debe indexarse' > codigo/node_modules/lib/index.js

# --- Binarios de distintos tamaños -------------------------------------------
head -c 204800  /dev/urandom > imagenes/foto_vacaciones.jpg      # 200 KB
head -c 51200   /dev/urandom > imagenes/logo.png                 #  50 KB
head -c 3500000 /dev/urandom > imagenes/panorama.jpg             # ~3.3 MB
echo "En realidad soy texto, no una imagen" > imagenes/falsa.png # extensión falsa
head -c 5242880 /dev/urandom > multimedia/podcast.mp3            #   5 MB
truncate -s 150M multimedia/conferencia.mp4                      # 150 MB (disperso)
truncate -s 1100M multimedia/pelicula.mkv                        # >1 GB (disperso)
tar czf comprimidos/codigo.tar.gz codigo/servidor.c codigo/analisis.py
head -c 800000 /dev/urandom > comprimidos/datos.zip
echo "x" > diminuto.txt

# --- Duplicados ---------------------------------------------------------------
cp imagenes/foto_vacaciones.jpg   respaldos/foto_vacaciones_copia.jpg
cp imagenes/panorama.jpg          respaldos/panorama.jpg
cp documentos/redes_tcp.txt       respaldos/redes_tcp_respaldo.txt

# --- Profundidad y permisos ---------------------------------------------------
echo "Archivo muy profundo para probar -maxdepth" > profundo/a/b/c/d/profundo.txt
echo "secreto" > privado/clave.txt
chmod 000 privado      # como root no genera error; como usuario normal sí

# --- Fechas variadas (touch -d) ----------------------------------------------
touch -d '2021-03-15 10:00' documentos/apuntes/bases_de_datos.txt comprimidos/datos.zip
touch -d '2022-07-02 18:30' imagenes/foto_vacaciones.jpg multimedia/podcast.mp3
touch -d '2023-11-20 09:15' documentos/apuntes/sistemas_operativos.md codigo/servidor.c
touch -d '2024-02-29 12:00' imagenes/panorama.jpg multimedia/pelicula.mkv
touch -d '2025-05-05 08:00' documentos/notas.html codigo/analisis.py imagenes/logo.png
touch -d '2026-01-10 16:45' documentos/redes_tcp.txt "documentos/Informe Final (v2).txt"
touch -d '2026-09-01 11:11' documentos/manual.pdf multimedia/conferencia.mp4

echo "Árbol de prueba creado en: $(pwd)"
find . -type f 2>/dev/null | wc -l | xargs echo "Archivos:"
