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

sub create_build_script {
    my ($self) = @_;
    my $captured = {
        builder => 'Module::Build',
        writes  => [ _sanitize_for_json({ %{$self} }) ],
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
