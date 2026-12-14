package File::Which;

use strict;
use warnings;
use Exporter 'import';
use File::Spec;

our $VERSION = '1.27';
our @EXPORT = qw(which);
our @EXPORT_OK = qw(which where);

sub where {
    my ($prog) = @_;
    return () unless defined $prog && length $prog;
    my @found;
    for my $dir (File::Spec->path()) {
        my $cand = File::Spec->catfile($dir, $prog);
        if (-f $cand && -x $cand) {
            push @found, $cand;
        }
    }
    return @found;
}

sub which {
    my ($prog) = @_;
    my ($first) = where($prog);
    return $first;
}

1;
