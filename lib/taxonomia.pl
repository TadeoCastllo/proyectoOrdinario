#!/usr/bin/env perl
# taxonomia.pl — organiza los archivos indexados según un criterio.
#
# Uso: taxonomia.pl --criterio C [opciones]
#
# Criterios:
#   extension   Documentos, Imágenes, Código, Audio_Video, Comprimidos, Otros
#   fecha       Año/Mes            (2026/11-noviembre/)
#   tamano      Diminuto (<10 KB), Pequeño (<1 MB), Mediano (<100 MB),
#               Grande (<1 GB), Enorme
#   nombre      inicial alfabética (A-Z, 0-9, Simbolos)
#
# Modos:
#   --modo vista   (defecto, seguro) crea un árbol de enlaces simbólicos en
#                  --destino (por defecto ./vista) sin tocar los originales.
#   --modo real    MUEVE los archivos dentro de --destino (por defecto, la raíz
#                  indexada). Guarda un log en datos/ para poder deshacer.
#
# Otras opciones:
#   --simular      muestra qué se haría, sin cambiar nada
#   --arbol        solo imprime el árbol resultante (previsualización)
#   --formato F    texto (defecto) | tsv   (para --arbol; lo usa la GUI)
#   --deshacer [LOG]  revierte un "--modo real" (por defecto, el último log)
use strict;
use warnings;
use utf8;
use FindBin qw($Bin);
use lib $Bin;
use Getopt::Long;
use File::Path qw(make_path);
use File::Basename qw(dirname basename);
use File::Copy qw(move);
use File::Spec;
use POSIX qw(strftime);
use Cwd qw(getcwd);
use Encode qw(encode decode);
use Texto qw(normalizar humano decodificar);

binmode STDOUT, ':encoding(UTF-8)';
binmode STDERR, ':encoding(UTF-8)';
@ARGV = map { decodificar($_) } @ARGV;

my %o = (modo => 'vista', formato => 'texto', datos => $ENV{DATOS} // Cwd::abs_path("$Bin/../datos"));
GetOptions(\%o, 'criterio=s', 'modo=s', 'destino=s', 'simular', 'arbol',
           'formato=s', 'datos=s', 'deshacer:s', 'ayuda|h')
    or die "Usa '$0 --ayuda' para ver las opciones.\n";

if ($o{ayuda}) {
    open my $fh, '<:encoding(UTF-8)', $0;
    while (<$fh>) { last if /^use strict/; next if $. == 1; s/^# ?//; print }
    exit 0;
}

# Rutas de sistema: el índice guarda texto UTF-8; el disco quiere bytes.
sub b { encode('UTF-8', $_[0]) }

exit deshacer($o{deshacer}) if defined $o{deshacer};

my $criterio = normalizar($o{criterio} // '');
$criterio = 'extension' if $criterio eq 'ext';
die "Indica --criterio extension|fecha|tamano|nombre\n"
    unless $criterio =~ /^(extension|fecha|tamano|nombre)$/;
die "Modo inválido: $o{modo} (vista|real)\n" unless $o{modo} =~ /^(vista|real)$/;

my %GRUPO;
my %LISTA = (
    'Documentos'  => [qw(pdf doc docx odt txt md markdown rst rtf tex xls xlsx ods csv tsv ppt pptx odp epub html htm)],
    'Imágenes'    => [qw(jpg jpeg png gif bmp svg webp tiff tif ico heic raw psd xcf)],
    'Código'      => [qw(c h cpp hpp cc java py rb pl pm js ts go rs php lua sql r sh bash zsh awk css json xml yml yaml ini conf cfg ipynb)],
    'Audio_Video' => [qw(mp3 wav flac ogg m4a aac opus mp4 mkv avi mov wmv webm flv mpg mpeg)],
    'Comprimidos' => [qw(zip rar 7z tar gz tgz bz2 xz zst tar.gz tar.bz2 tar.xz tar.zst iso deb rpm)],
);
for my $g (keys %LISTA) { $GRUPO{$_} = $g for @{ $LISTA{$g} } }
my @MES = qw(enero febrero marzo abril mayo junio julio agosto septiembre octubre noviembre diciembre);

# Ruta de la categoría (relativa) para un archivo del índice.
sub categoria {
    my ($a) = @_;
    if ($criterio eq 'extension') { return $GRUPO{ $a->{ext} } // 'Otros' }
    if ($criterio eq 'fecha') {
        my @t = localtime $a->{fecha};
        return sprintf('%04d/%02d-%s', $t[5] + 1900, $t[4] + 1, $MES[ $t[4] ]);
    }
    if ($criterio eq 'tamano') {
        my $s = $a->{tam};
        return $s < 10 * 1024    ? 'Diminuto'
             : $s < 1024 ** 2    ? 'Pequeño'
             : $s < 100 * 1024**2 ? 'Mediano'
             : $s < 1024 ** 3    ? 'Grande'
             :                     'Enorme';
    }
    # nombre
    my $ini = uc substr(normalizar($a->{nombre} =~ s/^\.+//r), 0, 1);
    return $ini =~ /^[A-ZÑ]$/ ? $ini : $ini =~ /^\d$/ ? '0-9' : 'Simbolos';
}

# --- Leer el índice --------------------------------------------------------
my $f_indice = "$o{datos}/indice.tsv";
open my $idx, '<:encoding(UTF-8)', $f_indice
    or die "No hay índice ($f_indice). Primero indexa un directorio.\n";
my $raiz;
if (open my $m, '<:encoding(UTF-8)', "$o{datos}/indice.meta") {
    while (<$m>) { $raiz = $1 if /^raiz=(.*)$/ }
}
my @archivos;
while (<$idx>) {
    chomp;
    my ($ruta, $nombre, $ext, $tam, $fecha) = split /\t/;
    my $a = { ruta => $ruta, nombre => $nombre, ext => $ext, tam => $tam, fecha => $fecha };
    $a->{cat} = categoria($a);
    push @archivos, $a;
}
close $idx;
@archivos = sort { $a->{cat} cmp $b->{cat} || lc $a->{nombre} cmp lc $b->{nombre} } @archivos;

# --- Previsualización --------------------------------------------------------
if ($o{arbol}) {
    if ($o{formato} eq 'tsv') {
        print join("\t", $_->{cat}, $_->{nombre}, $_->{tam}, $_->{ruta}), "\n" for @archivos;
    } else {
        imprimir_arbol();
    }
    exit 0;
}

if ($o{modo} eq 'vista') { crear_vista() } else { organizar_real() }
exit 0;

# ===========================================================================
sub imprimir_arbol {
    my %arbol;   # nodo: { _arch => [...], _n, _tam, hijo => {...} }
    for my $a (@archivos) {
        my $nodo = \%arbol;
        for my $parte (split m{/}, $a->{cat}) {
            $nodo = $nodo->{h}{$parte} //= {};
            $nodo->{n}++;
            $nodo->{tam} += $a->{tam};
        }
        push @{ $nodo->{arch} }, $a;
    }
    print "Organización por $criterio (" . scalar(@archivos) . " archivos)\n";
    my $rec;
    $rec = sub {
        my ($nodo, $pref) = @_;
        my @hijos = sort keys %{ $nodo->{h} || {} };
        my @arch  = @{ $nodo->{arch} || [] };
        my $total = @hijos + @arch;
        my $i = 0;
        for my $h (@hijos) {
            my $ult = ++$i == $total;
            my $n = $nodo->{h}{$h};
            printf "%s%s %s/  (%d, %s)\n", $pref, ($ult ? '└──' : '├──'), $h, $n->{n}, humano($n->{tam});
            $rec->($n, $pref . ($ult ? '    ' : '│   '));
        }
        for my $a (@arch) {
            my $ult = ++$i == $total;
            printf "%s%s %s\n", $pref, ($ult ? '└──' : '├──'), $a->{nombre};
        }
    };
    $rec->(\%arbol, '');
}

# Nombre libre dentro de un directorio: "foto.jpg" -> "foto (2).jpg"
sub nombre_libre {
    my ($dir, $nombre, $usados) = @_;
    my $cand = $nombre;
    my ($base, $ext) = $nombre =~ /^(.+?)(\.[^.]*)?$/;
    $ext //= '';
    my $k = 1;
    while ($usados->{"$dir/$cand"} || -e b("$dir/$cand") || -l b("$dir/$cand")) {
        $k++;
        $cand = "$base ($k)$ext";
    }
    $usados->{"$dir/$cand"} = 1;
    return "$dir/$cand";
}

sub crear_vista {
    my $dest = $o{destino} // getcwd() . '/vista';
    $dest = File::Spec->rel2abs($dest);
    my $marca = "$dest/.vista_ordinario";

    if (-e b($dest)) {
        opendir my $dh, b($dest) or die "No puedo abrir $dest: $!\n";
        my @cont = grep { !/^\.\.?$/ } readdir $dh;
        closedir $dh;
        if (@cont && !-e b($marca)) {
            die "$dest ya existe y no es una vista creada por este programa. "
              . "Elige otro --destino.\n";
        }
        if (@cont && !$o{simular}) {
            # Borra SOLO enlaces simbólicos y carpetas vacías de la vista anterior.
            system('find', b($dest), '-type', 'l', '-delete');
            system('find', b($dest), '-mindepth', '1', '-type', 'd', '-empty', '-delete');
        }
    }

    my (%usados, %carpetas);
    my $n = 0;
    for my $a (@archivos) {
        my $dir = "$dest/$a->{cat}";
        my $enlace = nombre_libre($dir, $a->{nombre}, \%usados);
        if ($o{simular}) {
            print "enlazar  $enlace  ->  $a->{ruta}\n";
        } else {
            make_path(b($dir)) unless $carpetas{$dir};
            symlink(b($a->{ruta}), b($enlace)) or warn "No pude crear $enlace: $!\n";
        }
        $carpetas{$dir} = 1;
        $n++;
    }
    if ($o{simular}) {
        print "(simulación) Se crearían $n enlaces en " . scalar(keys %carpetas) . " carpetas dentro de $dest\n";
        return;
    }
    make_path(b($dest));
    if (open my $mk, '>', b($marca)) { print $mk "Vista generada por taxonomia.pl (criterio: $criterio)\n" }
    print "Vista virtual creada en $dest\n";
    print "  $n enlaces simbólicos en " . scalar(keys %carpetas) . " carpetas (criterio: $criterio)\n";
    print "  Los archivos originales no se modificaron.\n";
}

sub organizar_real {
    my $dest = File::Spec->rel2abs($o{destino} // $raiz // die "No sé cuál es la raíz; usa --destino\n");
    my (%usados, @plan);
    for my $a (@archivos) {
        next unless -e b($a->{ruta});        # índice desactualizado
        my $dir = "$dest/$a->{cat}";
        next if dirname($a->{ruta}) eq $dir; # ya está en su lugar
        push @plan, [$a->{ruta}, nombre_libre($dir, $a->{nombre}, \%usados)];
    }
    unless (@plan) { print "No hay nada que mover: todo está organizado.\n"; return }

    if ($o{simular}) {
        print "mover  $_->[0]\n   ->  $_->[1]\n" for @plan;
        print "(simulación) Se moverían " . scalar(@plan) . " archivo(s). Nada fue modificado.\n";
        return;
    }

    my $log = "$o{datos}/movimientos_" . strftime('%Y%m%d_%H%M%S', localtime) . '.log';
    open my $lg, '>:encoding(UTF-8)', $log or die "No puedo escribir el log $log: $!\n";
    my %origenes;
    my $n = 0;
    for my $p (@plan) {
        my ($de, $a) = @$p;
        make_path(b(dirname($a)));
        if (move(b($de), b($a))) {
            print $lg "$de\t$a\n";
            $origenes{ dirname($de) } = 1;
            $n++;
        } else {
            warn "No pude mover $de: $!\n";
        }
    }
    close $lg;
    # Limpia las carpetas que quedaron vacías (sin subir más allá de la raíz).
    for my $d (sort { length $b <=> length $a } keys %origenes) {
        while ($d ne $dest && length $d > length($dest) && rmdir b($d)) { $d = dirname($d) }
    }
    print "Se movieron $n archivo(s) a $dest\n";
    print "Log para deshacer: $log\n";
    print "Deshacer con: ordinario.sh -t deshacer   (o taxonomia.pl --deshacer)\n";
    print "Recuerda reindexar (ordinario.sh -i $dest) para actualizar el índice.\n";
}

sub deshacer {
    my ($log) = @_;
    unless (length $log) {
        my @logs = sort glob(b("$o{datos}/movimientos_*.log"));
        die "No hay movimientos que deshacer.\n" unless @logs;
        $log = decode('UTF-8', $logs[-1]);
    }
    open my $lg, '<:encoding(UTF-8)', b($log) or die "No puedo leer $log: $!\n";
    my @mov = reverse map { chomp; [split /\t/] } <$lg>;
    close $lg;
    my ($ok, $fallos) = (0, 0);
    my %creadas;
    for my $m (@mov) {
        my ($orig, $actual) = @$m;
        if (!-e b($actual)) { warn "Ya no existe: $actual\n"; $fallos++; next }
        if (-e b($orig))    { warn "Ocupado, no se restaura: $orig\n"; $fallos++; next }
        if ($o{simular})    { print "restaurar  $actual  ->  $orig\n"; $ok++; next }
        make_path(b(dirname($orig)));
        if (move(b($actual), b($orig))) { $ok++; $creadas{ dirname($actual) } = 1 }
        else { warn "No pude restaurar $orig: $!\n"; $fallos++ }
    }
    if ($o{simular}) { print "(simulación) Se restaurarían $ok archivo(s).\n"; return 0 }
    for my $d (sort { length $b <=> length $a } keys %creadas) {
        rmdir b($d) and rmdir b(dirname($d));   # quita las carpetas de categoría vacías
    }
    rename b($log), b("$log.deshecho");
    print "Restaurados $ok archivo(s)" . ($fallos ? ", $fallos con problemas" : '') . ".\n";
    print "Recuerda reindexar para actualizar el índice.\n";
    return $fallos ? 1 : 0;
}
