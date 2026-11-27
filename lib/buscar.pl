#!/usr/bin/env perl
# buscar.pl — motor de búsqueda sobre datos/indice.tsv y datos/palabras.tsv
#
# Uso: buscar.pl [opciones] [CONSULTA]
#
# Consulta (por defecto todos los términos deben aparecer: AND):
#   redes tcp           documentos con "redes" Y "tcp"
#   tcp OR udp          documentos con "tcp" O "udp"
#   redes -udp          con "redes" pero SIN "udp"
#   red*                prefijo: red, redes, redondeo...
#   (las mayúsculas y los acentos dan igual: "Canción" = "cancion")
#
# Opciones:
#   --modo M         ambos (defecto) | contenido | nombre
#   --nombre REGEX   el nombre del archivo debe cumplir la expresión regular
#   --ext LISTA      extensiones separadas por coma: pdf,txt
#   --cat LISTA      categorías: documentos,imagenes,codigo,audio,comprimidos,otros
#   --min T          tamaño mínimo (500, 10K, 1.5M, 2G)
#   --max T          tamaño máximo
#   --desde F        modificado desde AAAA-MM-DD
#   --hasta F        modificado hasta AAAA-MM-DD
#   --propietario U  dueño del archivo
#   --orden O        relevancia (defecto) | tamaño | fecha | nombre | ruta
#   --asc / --desc   sentido del orden
#   --limite N       máximo de resultados (defecto 50, 0 = todos)
#   --formato F      texto (defecto) | tsv (para la GUI / otros scripts)
#   --sin-contexto   no mostrar la línea donde aparece la palabra
use strict;
use warnings;
use utf8;
use FindBin qw($Bin);
use Cwd ();
use lib $Bin;
# Solo "--" inicia una opción: así "-palabra" llega como exclusión en la consulta.
use Getopt::Long qw(:config no_ignore_case prefix_pattern=--);
use POSIX qw(strftime);
use Texto qw(tokenizar normalizar humano parsear_tamano parsear_fecha decodificar);

binmode STDOUT, ':encoding(UTF-8)';
binmode STDERR, ':encoding(UTF-8)';
@ARGV = map { decodificar($_) } @ARGV;
@ARGV = map { $_ eq '-h' ? '--ayuda' : $_ } @ARGV;

my %o = (modo => 'ambos', orden => 'relevancia', limite => 50, formato => 'texto',
         datos => $ENV{DATOS} // Cwd::abs_path("$Bin/../datos"));
GetOptions(\%o, 'modo=s', 'nombre=s', 'ext=s', 'cat=s', 'min=s', 'max=s',
           'desde=s', 'hasta=s', 'propietario=s', 'orden=s', 'asc', 'desc',
           'limite=i', 'formato=s', 'datos=s', 'sin-contexto', 'ayuda|h')
    or die "Usa '$0 --ayuda' para ver las opciones.\n";
uso(0) if $o{ayuda};

sub uso {
    open my $fh, '<:encoding(UTF-8)', $0;
    while (<$fh>) { last if /^use strict/; next if $. == 1; s/^# ?//; print }
    exit $_[0];
}

# --- Validación de opciones ------------------------------------------------
$o{orden} = 'tamaño' if $o{orden} eq 'tamano';
die "Modo inválido: $o{modo}\n"   unless $o{modo}   =~ /^(ambos|contenido|nombre)$/;
die "Orden inválido: $o{orden}\n" unless $o{orden}  =~ /^(relevancia|tamaño|fecha|nombre|ruta)$/;
die "Formato inválido: $o{formato}\n" unless $o{formato} =~ /^(texto|tsv)$/;

my $min   = parsear_tamano($o{min});
my $max   = parsear_tamano($o{max});
my $desde = parsear_fecha($o{desde});
my $hasta = parsear_fecha($o{hasta}, 1);
my %ext   = map { lc($_) =~ s/^\.//r => 1 } split /\s*,\s*/, ($o{ext} // '');
my $re_nombre;
if (defined $o{nombre}) {
    $re_nombre = eval { qr/$o{nombre}/i } or die "Expresión regular inválida: $o{nombre}\n";
}

# Categorías (deben coincidir con reportes.awk y taxonomia.pl).
my %CAT_EXT = (
    documentos  => [qw(pdf doc docx odt txt md markdown rst rtf tex xls xlsx ods csv tsv ppt pptx odp epub html htm)],
    imagenes    => [qw(jpg jpeg png gif bmp svg webp tiff tif ico heic raw psd xcf)],
    codigo      => [qw(c h cpp hpp cc java py rb pl pm js ts go rs php lua sql r sh bash zsh awk css json xml yml yaml ini conf cfg ipynb)],
    audio       => [qw(mp3 wav flac ogg m4a aac opus mp4 mkv avi mov wmv webm flv mpg mpeg)],
    comprimidos => [qw(zip rar 7z tar gz tgz bz2 xz zst tar.gz tar.bz2 tar.xz tar.zst iso deb rpm)],
);
my %EXT_CAT;
for my $c (keys %CAT_EXT) { $EXT_CAT{$_} = $c for @{ $CAT_EXT{$c} } }
my %cat;
for my $c (split /\s*,\s*/, normalizar($o{cat} // '')) {
    $c = 'audio' if $c =~ /^(video|audio\/video|multimedia)$/;
    die "Categoría desconocida: $c\n" unless $CAT_EXT{$c} || $c eq 'otros';
    $cat{$c} = 1;
}

# --- Parseo de la consulta -------------------------------------------------
# Resultado: @grupos = ( [términos AND], [términos AND], ... ) unidos por OR,
# y @excluir = términos que no deben aparecer.
my $consulta = join ' ', @ARGV;
my (@grupos, @excluir);
my $actual = [];
for my $pal (split ' ', $consulta) {
    if ($pal eq 'OR' || $pal eq '|') { push @grupos, $actual if @$actual; $actual = []; next }
    next if $pal eq 'AND';
    my $neg    = $pal =~ s/^-//;
    my $prefijo = $pal =~ s/\*$//;
    my @t = tokenizar($pal);
    if (!@t) { warn "Aviso: se ignora '$pal' (palabra vacía o muy común)\n" if length $pal; next }
    $t[-1] .= '*' if $prefijo;                # el * aplica a la última parte
    if ($neg) { push @excluir, @t } else { push @$actual, @t }
}
push @grupos, $actual if @$actual;
my @positivos = do { my %v; grep { !$v{$_}++ } map { @$_ } @grupos };
my @todos     = do { my %v; grep { !$v{$_}++ } @positivos, @excluir };

# --- Cargar el índice de metadatos aplicando los filtros --------------------
my $f_indice = "$o{datos}/indice.tsv";
open my $idx, '<:encoding(UTF-8)', $f_indice
    or die "No hay índice ($f_indice). Primero indexa un directorio.\n";
my $raiz = '';
if (open my $m, '<:encoding(UTF-8)', "$o{datos}/indice.meta") {
    while (<$m>) { $raiz = $1 if /^raiz=(.*)$/ }
}

my %doc;      # ruta -> { nombre ext tam fecha prop }
while (<$idx>) {
    chomp;
    my ($ruta, $nombre, $e, $tam, $fecha, $prop) = split /\t/;
    next if %ext && !$ext{$e};
    next if %cat && !$cat{ $EXT_CAT{$e} // 'otros' };
    next if defined $min   && $tam   < $min;
    next if defined $max   && $tam   > $max;
    next if defined $desde && $fecha < $desde;
    next if defined $hasta && $fecha > $hasta;
    next if defined $o{propietario} && $prop ne $o{propietario};
    next if $re_nombre && $nombre !~ $re_nombre;
    $doc{$ruta} = { nombre => $nombre, ext => $e, tam => $tam, fecha => $fecha,
                    prop => $prop, nnorm => normalizar($nombre) };
}
close $idx;

# --- Leer del índice invertido solo las filas de los términos buscados -----
my (%freq, %df, %total, $N);
if (@todos && $o{modo} ne 'nombre') {
    my (%exacto, @prefijos);
    for (@todos) { /^(.*)\*$/ ? push(@prefijos, $1) : ($exacto{$_} = 1) }
    my $f_pal = "$o{datos}/palabras.tsv";
    if (open my $p, '<:encoding(UTF-8)', $f_pal) {
        while (<$p>) {
            my $i = index($_, "\t");
            my $pal = substr($_, 0, $i);
            my @claves;
            push @claves, $pal if $exacto{$pal};
            for my $pre (@prefijos) { push @claves, "$pre*" if index($pal, $pre) == 0 }
            next unless @claves;
            chomp;
            my (undef, $ruta, $f) = split /\t/;
            for my $k (@claves) {
                $df{$k}{$ruta} = 1;
                $freq{$k}{$ruta} += $f if $doc{$ruta};
            }
        }
        close $p;
    } else {
        warn "Aviso: no hay índice de contenido ($f_pal); solo se busca por nombre.\n";
    }
    if (open my $d, '<:encoding(UTF-8)', "$o{datos}/docs.tsv") {
        while (<$d>) { my ($r, $t) = split /\t/; $total{$r} = $t; $N++ }
        close $d;
    }
}
$N ||= 1;
my %idf = map { my $n = keys %{ $df{$_} || {} }; ($_ => log(1 + $N / ($n || 1))) } @todos;

# ¿El documento contiene el término? (según el modo) -> puntaje parcial o undef
sub coincide {
    my ($ruta, $t) = @_;
    my $puntos;
    if ($o{modo} ne 'nombre' && (my $f = $freq{$t}{$ruta})) {
        my $tf = $f / (($total{$ruta} || 0) + 1);
        $puntos = $tf * $idf{$t};
    }
    if ($o{modo} ne 'contenido') {
        my $base = $t =~ s/\*$//r;
        if (index($doc{$ruta}{nnorm}, $base) >= 0) {
            $puntos = ($puntos // 0) + 0.1 * ($idf{$t} || 1);   # bonus por nombre
        }
    }
    return $puntos;
}

# --- Evaluar la consulta ---------------------------------------------------
my @res;
DOC: for my $ruta (keys %doc) {
    my $puntaje = 0;
    if (@grupos) {
        my $ok = 0;
        for my $g (@grupos) {
            my $s = 0;
            for my $t (@$g) {
                my $p = coincide($ruta, $t);
                next unless defined $p;
                $s += $p;
            }
            # El grupo se cumple solo si TODOS sus términos coinciden.
            if (!grep { !defined coincide($ruta, $_) } @$g) { $ok = 1; $puntaje = $s if $s > $puntaje }
        }
        next DOC unless $ok;
    }
    for my $t (@excluir) { next DOC if defined coincide($ruta, $t) }
    push @res, [$ruta, $puntaje];
}

# --- Ordenar --------------------------------------------------------------
my $orden = $o{orden};
$orden = 'ruta' if $orden eq 'relevancia' && !@positivos;
my %cmp = (
    'relevancia' => sub { $b->[1] <=> $a->[1] || $a->[0] cmp $b->[0] },
    'tamaño'     => sub { $doc{$b->[0]}{tam}   <=> $doc{$a->[0]}{tam}   || $a->[0] cmp $b->[0] },
    'fecha'      => sub { $doc{$b->[0]}{fecha} <=> $doc{$a->[0]}{fecha} || $a->[0] cmp $b->[0] },
    'nombre'     => sub { lc $doc{$a->[0]}{nombre} cmp lc $doc{$b->[0]}{nombre} },
    'ruta'       => sub { $a->[0] cmp $b->[0] },
);
my $f = $cmp{$orden};
@res = sort $f @res;
my $natural_asc = ($orden eq 'nombre' || $orden eq 'ruta');
@res = reverse @res if ($o{asc} && !$natural_asc) || ($o{desc} && $natural_asc);
my $total_res = @res;
splice @res, $o{limite} if $o{limite} > 0 && @res > $o{limite};

# --- Salida -----------------------------------------------------------------
if ($o{formato} eq 'tsv') {
    for (@res) {
        my $d = $doc{ $_->[0] };
        printf "%.4f\t%d\t%d\t%s\t%s\n", $_->[1], $d->{tam}, $d->{fecha}, $d->{ext}, $_->[0];
    }
    exit(@res ? 0 : 1);
}

my $desc = length $consulta ? "\"$consulta\"" : 'los filtros indicados';
printf "%d resultado(s) para %s%s\n", $total_res, $desc,
    ($total_res > @res ? " (se muestran " . scalar(@res) . ")" : '');
exit 1 unless @res;
printf "%3s  %8s  %10s  %10s  %s\n", '#', 'Puntaje', 'Tamaño', 'Fecha', 'Ruta';
my $i = 0;
for (@res) {
    my ($ruta, $p) = @$_;
    my $d = $doc{$ruta};
    my $rel = ($raiz && index($ruta, "$raiz/") == 0) ? substr($ruta, length($raiz) + 1) : $ruta;
    printf "%3d  %8s  %10s  %10s  %s\n", ++$i, (@positivos ? sprintf('%.4f', $p) : '-'),
        humano($d->{tam}), strftime('%Y-%m-%d', localtime $d->{fecha}), $rel;
    if (@positivos && !$o{'sin-contexto'}) {
        my $c = contexto($ruta, $d->{ext});
        print "                                        … $c …\n" if defined $c;
    }
}

# Primera línea del archivo que contiene alguno de los términos buscados.
sub contexto {
    my ($ruta, $e) = @_;
    return undef if $e eq 'pdf' || $e eq 'docx' || $e eq 'odt' || $doc{$ruta}{tam} > 2_000_000;
    open my $fh, '<:raw', $ruta or return undef;
    my @pat = map { s/\*$//r } @positivos;
    while (my $l = <$fh>) {
        return undef if $l =~ /\x00/;
        $l = decodificar($l);
        my $n = normalizar($l);
        next unless grep { $n =~ /\b\Q$_\E/ } @pat;
        $l =~ s/<[^>]*>//g;
        $l =~ s/\s+/ /g;
        $l =~ s/^ | $//g;
        return length($l) > 90 ? substr($l, 0, 87) . '...' : $l;
    }
    return undef;
}
