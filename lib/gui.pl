#!/usr/bin/env perl
# gui.pl — interfaz gráfica (Perl/Tk) del motor de búsqueda e indexación.
#
# No duplica lógica: cada pestaña ejecuta los mismos scripts que el CLI
# (indexar.sh, buscar.pl, reportes.sh, taxonomia.pl) y muestra su salida.
#
# Requiere Perl/Tk:  sudo dnf install perl-Tk   (Fedora/Nobara)
use strict;
use warnings;
use utf8;
use FindBin qw($Bin);
use Cwd qw(abs_path);
use Encode qw(decode encode);
use POSIX qw(strftime);
use Tk;
use Tk::NoteBook;
use Tk::ProgressBar;
use Tk::ROText;
use Tk::HList;
use Tk::Tree;
use Tk::ItemStyle;

my $LIB   = $Bin;
my $BASE  = abs_path("$Bin/..");
$ENV{DATOS}    //= "$BASE/datos";
$ENV{REPORTES} //= "$BASE/reportes";
my $DATOS = $ENV{DATOS};

# ------------------------------------------------------------- utilidades
sub meta {
    my %m;
    if (open my $fh, '<:encoding(UTF-8)', "$DATOS/indice.meta") {
        while (<$fh>) { chomp; my ($k, $v) = split /=/, $_, 2; $m{$k} = $v }
    }
    return \%m;
}

sub humano {
    my ($b) = @_;
    my @u = qw(B KB MB GB TB);
    my $i = 0;
    while ($b >= 1024 && $i < $#u) { $b /= 1024; $i++ }
    return $i == 0 ? "$b B" : sprintf('%.1f %s', $b, $u[$i]);
}

# Ejecuta un comando (sin shell) y devuelve (salida_texto, código_de_salida).
sub ejecutar {
    my @cmd = map { encode('UTF-8', $_) } @_;
    my $pid = open(my $fh, '-|') // return ("No se pudo ejecutar: $!", 1);
    if ($pid == 0) {
        open STDERR, '>&', \*STDOUT;
        exec @cmd or do { print "No se pudo ejecutar $cmd[0]: $!\n"; POSIX::_exit(127) };
    }
    binmode $fh, ':encoding(UTF-8)';
    local $/;
    my $out = <$fh> // '';
    close $fh;
    return ($out, $? >> 8);
}

# Doble fork: xdg-open queda independiente y no deja procesos zombis.
sub abrir_archivo {
    my ($ruta) = @_;
    my $pid = fork // return;
    if ($pid == 0) {
        POSIX::_exit(0) if fork;          # el hijo termina enseguida...
        open STDOUT, '>', '/dev/null'; open STDERR, '>', '/dev/null';
        exec 'xdg-open', encode('UTF-8', $ruta) or POSIX::_exit(1);   # ...el nieto abre
    }
    waitpid $pid, 0;
}

# --------------------------------------------------------------- ventana
my $mw = MainWindow->new(-title => 'Motor de Búsqueda e Indexación');
$mw->geometry('1050x680');
$mw->optionAdd('*font', 'Sans 10');
my $MONO = 'Monospace 10';

my $estado = '';
my $barra_estado = $mw->Label(-textvariable => \$estado, -anchor => 'w',
                              -relief => 'sunken', -padx => 6)
                      ->pack(-side => 'bottom', -fill => 'x');
sub actualizar_estado {
    my $m = meta();
    $estado = $m->{raiz}
        ? sprintf('Índice: %s   |   %s archivos   |   actualizado %s   |   %s error(es) de acceso',
                  $m->{raiz}, $m->{archivos}, strftime('%Y-%m-%d %H:%M', localtime $m->{fecha}),
                  $m->{errores} // 0)
        : 'Todavía no hay índice: empieza en la pestaña Indexar.';
}
actualizar_estado();

my $nb = $mw->NoteBook()->pack(-fill => 'both', -expand => 1, -padx => 4, -pady => 4);
my $t_idx = $nb->add('indexar',   -label => '  Indexar  ');
my $t_bus = $nb->add('buscar',    -label => '  Buscar  ');
my $t_rep = $nb->add('reportes',  -label => '  Reportes  ');
my $t_tax = $nb->add('taxonomia', -label => '  Taxonomía  ');

# ======================================================== Pestaña Indexar
my %idx = (dir => meta()->{raiz} // $ENV{HOME}, prof => '', excluir => '',
           incremental => 0, mime => 1, contenido => 1, progreso => 0, etapa => '');
{
    my $f = $t_idx->Frame->pack(-fill => 'x', -padx => 10, -pady => 10);
    $f->Label(-text => 'Carpeta:')->grid(-row => 0, -column => 0, -sticky => 'e');
    $f->Entry(-textvariable => \$idx{dir}, -width => 70)->grid(-row => 0, -column => 1, -sticky => 'we', -padx => 4);
    $f->Button(-text => 'Examinar…', -command => sub {
        my $d = $mw->chooseDirectory(-title => 'Carpeta a indexar', -initialdir => $idx{dir});
        $idx{dir} = $d if defined $d && length $d;
    })->grid(-row => 0, -column => 2);

    $f->Label(-text => 'Profundidad máx.:')->grid(-row => 1, -column => 0, -sticky => 'e', -pady => 4);
    $f->Entry(-textvariable => \$idx{prof}, -width => 6)->grid(-row => 1, -column => 1, -sticky => 'w', -padx => 4);
    $f->Label(-text => 'Excluir carpetas:')->grid(-row => 2, -column => 0, -sticky => 'e');
    $f->Entry(-textvariable => \$idx{excluir}, -width => 40)->grid(-row => 2, -column => 1, -sticky => 'w', -padx => 4);
    $f->Label(-text => '(además de .git y node_modules; separadas por espacio)', -fg => 'gray40')
      ->grid(-row => 3, -column => 1, -sticky => 'w', -padx => 4);

    my $o = $f->Frame->grid(-row => 4, -column => 1, -sticky => 'w', -pady => 6);
    $o->Checkbutton(-text => 'Incremental (solo lo nuevo o modificado)', -variable => \$idx{incremental})->pack(-side => 'left');
    $o->Checkbutton(-text => 'Detectar tipo MIME', -variable => \$idx{mime})->pack(-side => 'left', -padx => 10);
    $o->Checkbutton(-text => 'Índice de contenido', -variable => \$idx{contenido})->pack(-side => 'left');
    $f->gridColumnconfigure(1, -weight => 1);

    my $p = $t_idx->Frame->pack(-fill => 'x', -padx => 10);
    $idx{boton} = $p->Button(-text => 'Indexar', -width => 14, -command => \&indexar)->pack(-side => 'left');
    $p->ProgressBar(-variable => \$idx{progreso}, -width => 18, -length => 400, -from => 0, -to => 100,
                    -blocks => 1, -colors => [0, '#3182ce'])->pack(-side => 'left', -padx => 10);
    $p->Label(-textvariable => \$idx{etapa})->pack(-side => 'left');

    $idx{log} = $t_idx->Scrolled('ROText', -scrollbars => 'oe', -height => 12, -font => $MONO)
                      ->pack(-fill => 'both', -expand => 1, -padx => 10, -pady => 10);
}

sub indexar {
    my $dir = $idx{dir};
    unless (-d encode('UTF-8', $dir)) {
        $mw->messageBox(-icon => 'error', -title => 'Error', -message => "No existe la carpeta:\n$dir");
        return;
    }
    if (length $idx{prof} && $idx{prof} !~ /^\d+$/) {
        $mw->messageBox(-icon => 'error', -title => 'Error', -message => 'La profundidad debe ser un número.');
        return;
    }
    my @cmd = ("$LIB/indexar.sh");
    push @cmd, '-p', $idx{prof} if length $idx{prof};
    push @cmd, '-e', $_ for split ' ', $idx{excluir};
    push @cmd, '-n' if $idx{incremental};
    push @cmd, '-M' unless $idx{mime};
    push @cmd, '-C' unless $idx{contenido};
    push @cmd, $dir;

    $idx{log}->delete('1.0', 'end');
    $idx{progreso} = 0;
    $idx{etapa} = 'Iniciando…';
    $idx{boton}->configure(-state => 'disabled');

    my $pid = open(my $fh, '-|');
    unless (defined $pid) { $idx{log}->insert('end', "No se pudo ejecutar: $!\n"); return }
    if ($pid == 0) {
        open STDERR, '>&', \*STDOUT;
        { exec map { encode("UTF-8", $_) } @cmd }
        POSIX::_exit(127);
    }
    binmode $fh, ':encoding(UTF-8)';
    # Lectura asíncrona: la ventana sigue respondiendo mientras se indexa.
    $mw->fileevent($fh, readable => sub {
        my $linea = <$fh>;
        if (!defined $linea) {
            $mw->fileevent($fh, readable => '');
            close $fh;
            my $ok = $? == 0;
            $idx{progreso} = 100 if $ok;
            $idx{etapa} = $ok ? 'Terminado' : 'Terminó con errores';
            $idx{boton}->configure(-state => 'normal');
            actualizar_estado();
            return;
        }
        if ($linea =~ m{^ETAPA (\d+)/(\d+) (.*)}) {
            $idx{progreso} = 100 * ($1 - 1) / $2;
            $idx{etapa} = "Etapa $1 de $2";
        }
        $idx{log}->insert('end', $linea);
        $idx{log}->see('end');
    });
}

# ========================================================= Pestaña Buscar
my %bus = (q => '', modo => 'ambos', ext => '', min => '', max => '', desde => '',
           hasta => '', orden => 'relevancia', info => '');
my $lista;
{
    my $f = $t_bus->Frame->pack(-fill => 'x', -padx => 10, -pady => 8);
    $f->Label(-text => 'Buscar:')->pack(-side => 'left');
    my $e = $f->Entry(-textvariable => \$bus{q}, -width => 50)->pack(-side => 'left', -padx => 4, -fill => 'x', -expand => 1);
    $e->bind('<Return>' => \&buscar);
    $f->Optionmenu(-variable => \$bus{modo}, -options => [qw(ambos contenido nombre)])->pack(-side => 'left');
    $f->Button(-text => 'Buscar', -width => 10, -command => \&buscar)->pack(-side => 'left', -padx => 4);

    # Filtros en dos filas (grid) para que quepan en ventanas angostas.
    my $g = $t_bus->Frame->pack(-fill => 'x', -padx => 10);
    my @campos = (['Extensiones (pdf,txt)', 'ext', 0, 0], ['Tamaño mín. (10K)', 'min', 0, 2],
                  ['Tamaño máx. (1G)', 'max', 0, 4], ['Desde (AAAA-MM-DD)', 'desde', 1, 0],
                  ['Hasta (AAAA-MM-DD)', 'hasta', 1, 2]);
    for my $c (@campos) {
        my ($txt, $k, $r, $col) = @$c;
        $g->Label(-text => "$txt:")->grid(-row => $r, -column => $col, -sticky => 'e', -pady => 2);
        my $en = $g->Entry(-textvariable => \$bus{$k}, -width => 12)
                   ->grid(-row => $r, -column => $col + 1, -sticky => 'w', -padx => [4, 16]);
        $en->bind('<Return>' => \&buscar);
    }
    $g->Label(-text => 'Orden:')->grid(-row => 1, -column => 4, -sticky => 'e');
    $g->Optionmenu(-variable => \$bus{orden}, -options => [qw(relevancia tamaño fecha nombre ruta)])
      ->grid(-row => 1, -column => 5, -sticky => 'w', -padx => 4);
    $g->Button(-text => 'Limpiar filtros', -command => sub { $bus{$_} = '' for qw(ext min max desde hasta) })
      ->grid(-row => 1, -column => 6, -padx => 10);

    $t_bus->Label(-text => 'Operadores: palabras separadas = AND · OR · -excluir · prefijo*    (doble clic abre el archivo)',
                  -fg => 'gray40')->pack(-anchor => 'w', -padx => 10, -pady => [6, 0]);

    $lista = $t_bus->Scrolled('HList', -scrollbars => 'osoe', -columns => 5, -header => 1,
                              -selectmode => 'browse', -font => $MONO,
                              -command => sub { abrir_archivo($lista->info('data', $_[0])) })
                   ->pack(-fill => 'both', -expand => 1, -padx => 10, -pady => 6);
    my @cab = ('Puntaje', 'Tamaño', 'Fecha', 'Ext.', 'Ruta');
    $lista->header('create', $_, -text => $cab[$_]) for 0 .. $#cab;
    $lista->columnWidth(0, -char => 9); $lista->columnWidth(1, -char => 11);
    $lista->columnWidth(2, -char => 12); $lista->columnWidth(3, -char => 8);

    my $b = $t_bus->Frame->pack(-fill => 'x', -padx => 10, -pady => [0, 6]);
    $b->Label(-textvariable => \$bus{info})->pack(-side => 'left');
    $b->Button(-text => 'Abrir carpeta', -command => sub {
        my $sel = $lista->info('selection');
        abrir_archivo($lista->info('data', $sel->[0]) =~ s{/[^/]*$}{}r) if $sel && @$sel;
    })->pack(-side => 'right');
    $b->Button(-text => 'Abrir archivo', -command => sub {
        my $sel = $lista->info('selection');
        abrir_archivo($lista->info('data', $sel->[0])) if $sel && @$sel;
    })->pack(-side => 'right', -padx => 4);
}

sub buscar {
    my @cmd = ('perl', "$LIB/buscar.pl", '--formato', 'tsv', '--limite', 500,
               '--modo', $bus{modo}, '--orden', $bus{orden});
    for my $k (qw(ext min max desde hasta)) {
        push @cmd, "--$k", $bus{$k} if length $bus{$k};
    }
    push @cmd, '--', split ' ', $bus{q};
    my ($out, $rc) = ejecutar(@cmd);
    $lista->delete('all');
    if ($rc > 1) {
        $bus{info} = '';
        $mw->messageBox(-icon => 'error', -title => 'Error en la búsqueda', -message => $out);
        return;
    }
    my $raiz = meta()->{raiz} // '';
    my $n = 0;
    for my $l (split /\n/, $out) {
        my ($p, $tam, $fecha, $ext, $ruta) = split /\t/, $l;
        next unless defined $ruta;
        my $id = "r$n";               # id propio: HList usa "." como separador
        $lista->add($id, -data => $ruta);
        my $rel = index($ruta, "$raiz/") == 0 ? substr($ruta, length($raiz) + 1) : $ruta;
        my @v = ($p > 0 ? sprintf('%.4f', $p) : '-', humano($tam), strftime('%Y-%m-%d', localtime $fecha), $ext, $rel);
        $lista->itemCreate($id, $_, -text => $v[$_]) for 0 .. $#v;
        $n++;
    }
    $bus{info} = $n == 0 ? 'Sin resultados.' : "$n resultado(s)" . ($n >= 500 ? ' (máximo 500)' : '');
}

# ======================================================= Pestaña Reportes
my %rep = (tipo => 'resumen', top => 10, dias => 365);
my $texto_rep;
{
    my $f = $t_rep->Frame->pack(-fill => 'x', -padx => 10, -pady => 8);
    $f->Label(-text => 'Reporte:')->pack(-side => 'left');
    $f->Optionmenu(-variable => \$rep{tipo}, -command => sub { generar_reporte() if $texto_rep },
                   -options => [qw(resumen grandes extensiones categorias tamanos fechas antiguos
                                   directorios propietarios sospechosos duplicados todos)])->pack(-side => 'left', -padx => 4);
    $f->Label(-text => 'Top N:')->pack(-side => 'left', -padx => [10, 0]);
    $f->Entry(-textvariable => \$rep{top}, -width => 5)->pack(-side => 'left');
    $f->Label(-text => 'Días (antiguos):')->pack(-side => 'left', -padx => [10, 0]);
    $f->Entry(-textvariable => \$rep{dias}, -width => 6)->pack(-side => 'left');
    $f->Button(-text => 'Generar', -width => 10, -command => \&generar_reporte)->pack(-side => 'left', -padx => 10);

    my $x = $t_rep->Frame->pack(-side => 'bottom', -fill => 'x', -padx => 10, -pady => [0, 8]);
    $x->Button(-text => 'Exportar HTML…', -command => [\&exportar, 'html'])->pack(-side => 'right');
    $x->Button(-text => 'Exportar CSV…',  -command => [\&exportar, 'csv'])->pack(-side => 'right', -padx => 4);
    $x->Button(-text => 'Guardar texto…', -command => [\&exportar, 'texto'])->pack(-side => 'right');

    $texto_rep = $t_rep->Scrolled('ROText', -scrollbars => 'osoe', -wrap => 'none', -font => $MONO)
                       ->pack(-fill => 'both', -expand => 1, -padx => 10, -pady => [0, 6]);
}

sub args_reporte {
    my @a = ('-n', ($rep{top} =~ /^\d+$/ ? $rep{top} : 10), '-d', ($rep{dias} =~ /^\d+$/ ? $rep{dias} : 365));
    return @a;
}

sub generar_reporte {
    $mw->Busy;
    my ($out, $rc) = ejecutar("$LIB/reportes.sh", args_reporte(), '-o', '-', $rep{tipo});
    $mw->Unbusy;
    $texto_rep->delete('1.0', 'end');
    $texto_rep->insert('end', $out);
}

sub exportar {
    my ($formato) = @_;
    my %ext = (html => '.html', csv => '.csv', texto => '.txt');
    my $f = $mw->getSaveFile(-title => 'Exportar reporte', -initialdir => $ENV{REPORTES},
                             -initialfile => "$rep{tipo}$ext{$formato}", -defaultextension => $ext{$formato});
    return unless defined $f && length $f;
    my ($out, $rc) = ejecutar("$LIB/reportes.sh", args_reporte(), '-f', $formato, '-o', $f, $rep{tipo});
    if ($rc == 0) {
        my $r = $mw->messageBox(-title => 'Reporte exportado', -type => 'YesNo',
                                -message => "Guardado en:\n$f\n\n¿Abrirlo ahora?");
        abrir_archivo($f) if $r =~ /yes/i;
    } else {
        $mw->messageBox(-icon => 'error', -title => 'Error', -message => $out);
    }
}

# ====================================================== Pestaña Taxonomía
my %tax = (criterio => 'extension', modo => 'vista', destino => "$BASE/vista", info => '');
my $arbol;
{
    my $f = $t_tax->Frame->pack(-fill => 'x', -padx => 10, -pady => 8);
    $f->Label(-text => 'Criterio:')->pack(-side => 'left');
    $f->Optionmenu(-variable => \$tax{criterio}, -options => [qw(extension fecha tamano nombre)],
                   -command => sub { previsualizar() if $arbol })->pack(-side => 'left', -padx => 4);
    $f->Button(-text => 'Previsualizar', -command => \&previsualizar)->pack(-side => 'left', -padx => 6);

    my $m = $t_tax->Frame->pack(-fill => 'x', -padx => 10);
    $m->Radiobutton(-text => 'Vista virtual (enlaces simbólicos, no toca los originales)',
                    -variable => \$tax{modo}, -value => 'vista')->pack(-side => 'left');
    $m->Radiobutton(-text => 'Organizar real (mueve los archivos)',
                    -variable => \$tax{modo}, -value => 'real')->pack(-side => 'left', -padx => 10);

    my $d = $t_tax->Frame->pack(-fill => 'x', -padx => 10, -pady => 4);
    $d->Label(-text => 'Carpeta de la vista:')->pack(-side => 'left');
    $d->Entry(-textvariable => \$tax{destino}, -width => 60)->pack(-side => 'left', -padx => 4, -fill => 'x', -expand => 1);
    $d->Button(-text => 'Examinar…', -command => sub {
        my $x = $mw->chooseDirectory(-title => 'Carpeta para la vista');
        $tax{destino} = $x if defined $x && length $x;
    })->pack(-side => 'left');

    $arbol = $t_tax->Scrolled('Tree', -scrollbars => 'osoe', -separator => '/', -font => $MONO,
                              -selectmode => 'browse')
                   ->pack(-fill => 'both', -expand => 1, -padx => 10, -pady => 6);

    my $b = $t_tax->Frame->pack(-fill => 'x', -padx => 10, -pady => [0, 8]);
    $b->Label(-textvariable => \$tax{info})->pack(-side => 'left');
    $b->Button(-text => 'Deshacer última organización real', -command => \&deshacer)->pack(-side => 'right');
    $b->Button(-text => 'Aplicar', -width => 10, -command => \&aplicar_taxonomia)->pack(-side => 'right', -padx => 6);
}

sub previsualizar {
    my ($out, $rc) = ejecutar('perl', "$LIB/taxonomia.pl", '--criterio', $tax{criterio}, '--arbol', '--formato', 'tsv');
    $arbol->delete('all');
    if ($rc) { $tax{info} = $out; return }
    my (%nodo, %n, %tam);
    my $i = 0;
    my @filas = map { [split /\t/] } grep { length } split /\n/, $out;
    for my $f (@filas) {            # totales por carpeta
        my $p = '';
        for my $parte (split m{/}, $f->[0]) {
            $p = length $p ? "$p/$parte" : $parte;
            $n{$p}++; $tam{$p} += $f->[2];
        }
    }
    for my $f (@filas) {
        my ($cat, $nombre, $t, $ruta) = @$f;
        my $p = '';
        for my $parte (split m{/}, $cat) {
            $p = length $p ? "$p/$parte" : $parte;
            next if $nodo{$p}++;
            $arbol->add($p, -text => "$parte/   ($n{$p} archivos, " . humano($tam{$p}) . ')');
        }
        $arbol->add("$cat/#" . $i++, -text => $nombre, -data => $ruta);
    }
    $arbol->autosetmode;
    # Las carpetas de primer nivel abiertas; las de fecha (año/mes) cerradas.
    for my $p (keys %nodo) { $arbol->close($p) if $p =~ m{/} }
    $tax{info} = scalar(@filas) . " archivos en " . scalar(grep { !m{/} } keys %nodo) . " categorías";
    $arbol->bind('<Double-1>' => sub {
        my $sel = $arbol->info('selection');
        return unless $sel && @$sel;
        my $data = $arbol->info('data', $sel->[0]);
        abrir_archivo($data) if defined $data;
    });
}

sub aplicar_taxonomia {
    my @cmd = ('perl', "$LIB/taxonomia.pl", '--criterio', $tax{criterio});
    if ($tax{modo} eq 'real') {
        my ($sim) = ejecutar(@cmd, '--modo', 'real', '--simular');
        my ($resumen) = $sim =~ /(\(simulación\).*|No hay nada.*)$/m;
        my $r = $mw->messageBox(-icon => 'warning', -type => 'YesNo', -title => 'Organizar real',
            -message => ($resumen // '') . "\n\nEsto MUEVE los archivos originales.\n"
                      . "Se guardará un log para poder deshacer.\n\n¿Continuar?");
        return unless $r =~ /yes/i;
        push @cmd, '--modo', 'real';
    } else {
        push @cmd, '--destino', $tax{destino};
    }
    my ($out, $rc) = ejecutar(@cmd);
    $mw->messageBox(-icon => ($rc ? 'error' : 'info'), -title => 'Taxonomía', -message => $out);
    if ($rc == 0 && $tax{modo} eq 'real') {
        my $raiz = meta()->{raiz};
        ejecutar("$LIB/indexar.sh", '-q', $raiz) if $raiz;   # el índice ya no es válido
        actualizar_estado();
        previsualizar();
    }
}

sub deshacer {
    my ($sim, $rc0) = ejecutar('perl', "$LIB/taxonomia.pl", '--deshacer', '--simular');
    if ($rc0) { $mw->messageBox(-icon => 'info', -title => 'Deshacer', -message => $sim); return }
    my ($res) = $sim =~ /(\(simulación\).*)$/m;
    my $r = $mw->messageBox(-type => 'YesNo', -title => 'Deshacer', -message => ($res // $sim) . "\n\n¿Restaurar?");
    return unless $r =~ /yes/i;
    my ($out, $rc) = ejecutar('perl', "$LIB/taxonomia.pl", '--deshacer');
    $mw->messageBox(-icon => ($rc ? 'warning' : 'info'), -title => 'Deshacer', -message => $out);
    my $raiz = meta()->{raiz};
    ejecutar("$LIB/indexar.sh", '-q', $raiz) if $raiz;
    actualizar_estado();
}

# Modo de prueba: GUI_PRUEBA=pestaña abre esa pestaña y ejecuta su acción.
if (my $p = $ENV{GUI_PRUEBA}) {
    $mw->after(300, sub {
        $nb->raise($p);
        if ($p eq 'buscar')    { $bus{q} = 'redes tcp'; buscar() }
        if ($p eq 'reportes')  { $rep{tipo} = 'extensiones'; generar_reporte() }
        if ($p eq 'taxonomia') { $tax{criterio} = 'fecha'; previsualizar(); $arbol->open('2026') }
        if ($p eq 'indexar')   { indexar() }
    });
}

MainLoop;
