package Texto;
# Utilidades de texto compartidas por palabras.pl y buscar.pl.
# Así el índice y las consultas normalizan las palabras exactamente igual.
use strict;
use warnings;
use utf8;
use Unicode::Normalize qw(NFD);
use Exporter 'import';

our @EXPORT_OK = qw(normalizar tokenizar es_stopword decodificar humano
                    parsear_tamano parsear_fecha);

# Stopwords en español (más algunas muy comunes en inglés, porque el
# código fuente y la documentación técnica suelen mezclar ambos idiomas).
my %STOP = map { $_ => 1 } qw(
  a al algo algun alguna algunas alguno algunos ante antes aqui asi aun
  bajo bien cada casi como con contra cual cuales cuando de del desde donde
  dos el ella ellas ello ellos en entre era eran es esa esas ese eso esos
  esta estaba estan estar estas este esto estos fue fueron ha habia han hasta
  hay la las le les lo los mas me mi mis mucho muy nada ni no nos nosotros o
  os otra otras otro otros para pero poco por porque que quien se sea segun
  ser si sin sino sobre solo son su sus tambien tan tanto te tiene tienen
  todo todos tu tus un una unas uno unos usted ya yo
  the and for are with this that from not but you have has was were
);

sub es_stopword { return exists $STOP{ $_[0] } }

# Convierte bytes a texto Perl: intenta UTF-8 y, si falla, Latin-1.
sub decodificar {
    my ($bytes) = @_;
    my $texto = eval { Encode::decode('UTF-8', $bytes, Encode::FB_CROAK()) };
    $texto = Encode::decode('ISO-8859-1', $bytes) unless defined $texto;
    return $texto;
}

# minúsculas + sin acentos ("Canción" -> "cancion"); la ñ se conserva.
sub normalizar {
    my ($t) = @_;
    $t = lc $t;
    $t =~ s/ñ/\x{1}/g;                  # protege la ñ antes de NFD
    $t = NFD($t);
    $t =~ s/\p{Mn}//g;                  # elimina marcas diacríticas
    $t =~ s/\x{1}/ñ/g;
    return $t;
}

# Devuelve la lista de términos útiles de un texto (ya normalizados).
sub tokenizar {
    my ($t) = @_;
    $t = normalizar($t);
    my @tok;
    for my $p (split /[^\p{L}\p{N}]+/, $t) {
        next if length($p) < 2 || length($p) > 40;
        next if $p =~ /^\d+$/ && length($p) < 4;   # números cortos = ruido
        next if exists $STOP{$p};
        push @tok, $p;
    }
    return @tok;
}

sub humano {
    my ($b) = @_;
    my @u = qw(B KB MB GB TB);
    my $i = 0;
    while ($b >= 1024 && $i < $#u) { $b /= 1024; $i++ }
    return $i == 0 ? "$b B" : sprintf("%.1f %s", $b, $u[$i]);
}

# "10K", "1.5M", "2G", "500" -> bytes
sub parsear_tamano {
    my ($s) = @_;
    return undef unless defined $s && length $s;
    $s =~ /^\s*([\d.]+)\s*([KMGT]?)i?B?\s*$/i
        or die "Tamaño inválido: '$s' (ejemplos: 500, 10K, 1.5M, 2G)\n";
    my %m = ('' => 1, K => 1024, M => 1024**2, G => 1024**3, T => 1024**4);
    return int($1 * $m{ uc $2 });
}

# "AAAA-MM-DD" -> epoch (hora local). $fin=1 da el último segundo del día.
sub parsear_fecha {
    my ($s, $fin) = @_;
    return undef unless defined $s && length $s;
    require Time::Local;
    $s =~ /^(\d{4})-(\d{1,2})-(\d{1,2})$/
        or die "Fecha inválida: '$s' (formato AAAA-MM-DD)\n";
    my $t = eval { Time::Local::timelocal(0, 0, 0, $3, $2 - 1, $1) };
    die "Fecha inválida: '$s'\n" unless defined $t;
    return $fin ? $t + 86399 : $t;
}

require Encode;
1;
