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

sub WriteMakefile {
    my (%args) = @_;
    push @{ $CAPTURED->{writes} }, \%args;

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

1;
