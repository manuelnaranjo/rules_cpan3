package Module::Build;

use strict;
use warnings;
use JSON::PP qw(encode_json);

our $VERSION = '0.4234';

sub new {
    my ($class, %args) = @_;
    return bless \%args, $class;
}

sub subclass {
    my ($class, %args) = @_;
    my $sub = $args{class} || 'Module::Build::Custom';
    no strict 'refs';
    @{"${sub}::ISA"} = ($class);
    return $sub;
}

sub create_build_script {
    my ($self) = @_;
    my $captured = {
        builder => 'Module::Build',
        writes  => [ { %{$self} } ],
    };

    if (my $out = $ENV{CPAN_SHIM_OUT}) {
        open my $fh, '>', $out or die "Cannot open $out: $!";
        print {$fh} encode_json($captured);
        close $fh;
    }
    return 1;
}

sub dispatch {
    my ($self, $action, %args) = @_;
    return 1;
}

sub prompt {
    my ($self, $msg, $default) = @_;
    return defined $default ? $default : '';
}

sub y_n {
    my ($self, $msg, $default) = @_;
    return (defined $default && $default =~ /^y/i) ? 1 : 0;
}

1;
