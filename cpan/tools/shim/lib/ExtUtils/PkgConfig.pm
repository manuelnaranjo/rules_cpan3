package ExtUtils::PkgConfig;

use strict;
use warnings;
use JSON::PP qw(encode_json);

our $VERSION = '1.16';

sub find {
    my ($class, @pkgs) = @_;
    if (my $log = $ENV{CPAN_SHIM_TOOL_LOG}) {
        if (open my $fh, '>>', $log) {
            print {$fh} encode_json({ tool => 'ExtUtils::PkgConfig', pkgs => \@pkgs }) . "\n";
            close $fh;
        }
    }
    return (
        modversion => '99.0.0',
        cflags     => '-I/shim/include',
        libs       => '-L/shim/lib',
    );
}

sub exists     { return 1; }
sub modversion { return '99.0.0'; }
sub cflags     { return '-I/shim/include'; }
sub libs       { return '-L/shim/lib'; }

1;
