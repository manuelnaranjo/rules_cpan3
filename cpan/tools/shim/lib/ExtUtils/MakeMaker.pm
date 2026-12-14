package ExtUtils::MakeMaker;

use strict;
use warnings;
use Exporter 'import';
use JSON::PP qw(encode_json);

our $VERSION = '7.70';
our @EXPORT = qw(WriteMakefile prompt);

my $CAPTURED = {
    builder => 'ExtUtils::MakeMaker',
    writes  => [],
};

sub prompt {
    my ($msg, $default) = @_;
    return defined $default ? $default : '';
}

sub _sanitize_for_json {
    my ($val) = @_;
    my $ref = ref $val;
    return $val unless $ref;
    if ($ref eq 'ARRAY') {
        return [ map { _sanitize_for_json($_) } @{$val} ];
    }
    if ($ref eq 'HASH') {
        my %out;
        for my $k (keys %{$val}) {
            $out{$k} = _sanitize_for_json($val->{$k});
        }
        return \%out;
    }
    return "$val";
}

sub WriteMakefile {
    my (%args) = @_;
    push @{ $CAPTURED->{writes} }, _sanitize_for_json(\%args);

    if (my $out = $ENV{CPAN_SHIM_OUT}) {
        open my $fh, '>', $out or die "Cannot open $out: $!";
        print {$fh} encode_json($CAPTURED);
        close $fh;
    }
    return bless \%args, __PACKAGE__;
}

sub WriteEmptyMakefile {
    my (%args) = @_;
    return WriteMakefile(%args);
}

sub parse_version {
    my ($self, $file) = @_;
    return '0.00' unless defined $file && open my $fh, '<', $file;
    while (my $line = <$fh>) {
        if ($line =~ /\$VERSION\s*=\s*['"]?([0-9._]+)['"]?/) {
            close $fh;
            return $1;
        }
    }
    close $fh;
    return '0.00';
}

{
    package MM;
    sub parse_version { shift; return ExtUtils::MakeMaker->parse_version(@_); }
}

1;
