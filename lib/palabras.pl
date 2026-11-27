#!/usr/bin/env perl
# palabras.pl — construye el índice invertido de contenido.
#
# Lee datos/indice.tsv y, para cada documento de texto, cuenta la frecuencia
# de cada palabra (normalizada: minúsculas, sin acentos, sin stopwords).
#
# Genera:
#   datos/palabras.tsv   palabra  ruta  frecuencia      (índice invertido)
#   datos/docs.tsv       ruta  total_palabras  fecha  tamaño   (para TF-IDF
#                        y para el reindexado incremental)
#
# Uso: palabras.pl [--incremental] [--datos DIR] [--max-mb N]
use strict;
use warnings;
use utf8;
use FindBin qw($Bin);
use Cwd ();
use lib $Bin;
use Getopt::Long;
use Texto qw(tokenizar decodificar);

binmode STDOUT, ':encoding(UTF-8)';
binmode STDERR, ':encoding(UTF-8)';

my $datos       = $ENV{DATOS} // Cwd::abs_path("$Bin/../datos");
my $incremental = 0;
my $max_mb      = 20;
my $silencioso  = 0;
GetOptions(
    'silencioso'  => \$silencioso,
    'datos=s'     => \$datos,
    'incremental' => \$incremental,
    'max-mb=i'    => \$max_mb,
) or die "Uso: $0 [--incremental] [--datos DIR] [--max-mb N]\n";

my $f_indice   = "$datos/indice.tsv";
my $f_palabras = "$datos/palabras.tsv";
my $f_docs     = "$datos/docs.tsv";

# Extensiones que se leen tal cual como texto.
my %TEXTO = map { $_ => 1 } qw(
  txt md markdown rst sh bash zsh c h cpp hpp cc java py rb pl pm js ts go rs
  php lua sql r tex csv tsv json xml yml yaml ini conf cfg log awk css
  html htm xhtml
);
my %HTML = map { $_ => 1 } qw(html htm xhtml xml);

my $tiene_pdftotext = system('command -v pdftotext >/dev/null 2>&1') == 0;
my $tiene_unzip     = system('command -v unzip >/dev/null 2>&1') == 0;

# --- Datos previos (solo en modo incremental) -----------------------------
my (%doc_prev, %filas_prev);
if ($incremental && -s $f_docs && -s $f_palabras) {
    open my $d, '<:encoding(UTF-8)', $f_docs or die "$f_docs: $!\n";
    while (<$d>) {
        chomp;
        my ($ruta, $total, $fecha, $tam) = split /\t/;
        $doc_prev{$ruta} = { total => $total, clave => "$fecha\t$tam" };
    }
    close $d;
    open my $p, '<:encoding(UTF-8)', $f_palabras or die "$f_palabras: $!\n";
    while (<$p>) {
        my ($pal, $ruta) = split /\t/, $_, 3;
        push @{ $filas_prev{$ruta} }, $_;
    }
    close $p;
}

# --- Recorrer el índice ----------------------------------------------------
open my $idx, '<:encoding(UTF-8)', $f_indice
    or die "No existe $f_indice. Primero indexa un directorio.\n";

my $tmp_p = "$f_palabras.tmp";
my $tmp_d = "$f_docs.tmp";
open my $out_p, '>:encoding(UTF-8)', $tmp_p or die "$tmp_p: $!\n";
open my $out_d, '>:encoding(UTF-8)', $tmp_d or die "$tmp_d: $!\n";

my ($leidos, $reusados, $saltados) = (0, 0, 0);
while (my $linea = <$idx>) {
    chomp $linea;
    my ($ruta, $nombre, $ext, $tam, $fecha, undef, undef, $mime) = split /\t/, $linea;
    next unless es_indexable($ext, $mime);
    if ($tam > $max_mb * 1024 * 1024) { $saltados++; next }

    # ¿Sin cambios desde la última vez? Se copian sus filas tal cual.
    my $prev = $doc_prev{$ruta};
    if ($prev && $prev->{clave} eq "$fecha\t$tam") {
        print $out_p @{ $filas_prev{$ruta} || [] };
        print $out_d join("\t", $ruta, $prev->{total}, $fecha, $tam), "\n";
        $reusados++;
        next;
    }

    my $texto = extraer_texto($ruta, $ext);
    next unless defined $texto;

    my %freq;
    my $total = 0;
    for my $t (tokenizar($texto)) { $freq{$t}++; $total++ }
    # El nombre del archivo también cuenta como contenido (con poco peso).
    $nombre =~ s/\.[^.]+$//;
    $freq{$_}++ for tokenizar($nombre);
    next unless %freq;

    print $out_p "$_\t$ruta\t$freq{$_}\n" for sort keys %freq;
    print $out_d join("\t", $ruta, $total, $fecha, $tam), "\n";
    $leidos++;
}
close $idx;
close $out_p;
close $out_d;

rename $tmp_p, $f_palabras or die "No pude escribir $f_palabras: $!\n";
rename $tmp_d, $f_docs     or die "No pude escribir $f_docs: $!\n";

my $msg = "Contenido: $leidos documento(s) leído(s)";
$msg .= ", $reusados sin cambios" if $incremental;
$msg .= ", $saltados omitido(s) por tamaño (> $max_mb MB)" if $saltados;
print "$msg\n" unless $silencioso;
print "Aviso: pdftotext no está instalado; los PDF no se indexan.\n"
    unless $tiene_pdftotext;

# ---------------------------------------------------------------------------
sub es_indexable {
    my ($ext, $mime) = @_;
    return 1 if $TEXTO{$ext};
    return $tiene_pdftotext if $ext eq 'pdf';
    return $tiene_unzip     if $ext eq 'docx' || $ext eq 'odt';
    # Archivos sin extensión conocida pero que `file` reconoce como texto.
    return 1 if defined $mime && $mime =~ m{^text/};
    return 0;
}

sub leer_crudo {
    my ($ruta) = @_;
    open my $fh, '<:raw', $ruta or return undef;
    local $/;
    my $b = <$fh>;
    close $fh;
    return $b // '';
}

# Lee la salida de un comando sin pasar por la shell (rutas con espacios OK).
sub leer_comando {
    my @cmd = @_;
    my $pid = open(my $fh, '-|') // return undef;
    if ($pid == 0) {
        open STDERR, '>', '/dev/null';
        exec @cmd or exit 127;
    }
    binmode $fh, ':raw';
    local $/;
    my $b = <$fh>;
    close $fh;
    return $? == 0 ? $b : undef;
}

sub quitar_etiquetas {
    my ($t) = @_;
    $t =~ s{<(script|style)\b.*?</\1>}{ }gis;
    $t =~ s{<[^>]*>}{ }gs;
    my %ent = (amp => '&', lt => '<', gt => '>', quot => '"', nbsp => ' ',
               aacute => 'á', eacute => 'é', iacute => 'í', oacute => 'ó',
               uacute => 'ú', ntilde => 'ñ');
    $t =~ s/&(\w+);/exists $ent{lc $1} ? $ent{lc $1} : ' '/ge;
    $t =~ s/&#(\d+);/chr($1)/ge;
    return $t;
}

sub extraer_texto {
    my ($ruta, $ext) = @_;
    my $bytes;
    if ($ext eq 'pdf') {
        $bytes = leer_comando('pdftotext', '-q', '-enc', 'UTF-8', $ruta, '-');
    } elsif ($ext eq 'docx') {
        $bytes = leer_comando('unzip', '-p', $ruta, 'word/document.xml');
        $bytes =~ s{</w:p>}{\n}g if defined $bytes;
    } elsif ($ext eq 'odt') {
        $bytes = leer_comando('unzip', '-p', $ruta, 'content.xml');
    } else {
        $bytes = leer_crudo($ruta);
        # Un NUL en los primeros KB delata un binario disfrazado de texto.
        return undef if defined $bytes && substr($bytes, 0, 8192) =~ /\x00/;
    }
    return undef unless defined $bytes;
    my $texto = decodificar($bytes);
    $texto = quitar_etiquetas($texto)
        if $HTML{$ext} || $ext eq 'docx' || $ext eq 'odt';
    return $texto;
}
