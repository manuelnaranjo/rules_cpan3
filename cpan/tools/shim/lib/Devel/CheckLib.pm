package Devel::CheckLib;

use strict;
use warnings;
use Exporter 'import';
use JSON::PP qw(encode_json);

our $VERSION = '1.16';
our @EXPORT = qw(check_lib assert_lib check_lib_or_exit);

sub _record_probe {
    my (%args) = @_;
    my $log = $ENV{CPAN_SHIM_TOOL_LOG};
    return unless $log;
    open my $fh, '>>', $log or return;
    print {$fh} encode_json({ tool => 'Devel::CheckLib', args => \%args }) . "\n";
    close $fh;
}

sub check_lib {
    my (%args) = @_;
    _record_probe(%args);
    return 1;
}

sub assert_lib {
    my (%args) = @_;
    _record_probe(%args);
    return 1;
}

sub check_lib_or_exit {
    my (%args) = @_;
    _record_probe(%args);
    return 1;
}

1;
