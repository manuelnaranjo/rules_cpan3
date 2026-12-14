package Module::Build::XSUtil;

use strict;
use warnings;
use File::Basename qw(dirname);
use File::Path qw(make_path);
use parent 'Module::Build';

sub new {
    my ($class, %args) = @_;
    my $self = $class->SUPER::new(%args);
    if (my $ppport = $args{generate_ppport_h}) {
        my $dir = dirname($ppport);
        make_path($dir) if $dir && !-d $dir;
        eval {
            require Devel::PPPort;
            Devel::PPPort::WriteFile($ppport);
        };
    }
    if (my $xshelper = $args{generate_xshelper_h}) {
        my $dir = dirname($xshelper);
        make_path($dir) if $dir && !-d $dir;
        if (open my $fh, '>', $xshelper) {
            print {$fh} <<'EOF';
#ifndef XSHELPER_H
#define XSHELPER_H
#include "EXTERN.h"
#include "perl.h"
#include "XSUB.h"
#include "ppport.h"
#ifndef newSVpvs_share
#define newSVpvs_share(s) newSVpvn_share(s, sizeof(s)-1, 0)
#endif
#ifndef PERL_UNUSED_VAR
#define PERL_UNUSED_VAR(x) ((void)x)
#endif
#endif
EOF
            close $fh;
        }
    }
    return $self;
}

sub pureperl_only { return 0; }
sub cc_warnings { return 1; }

1;
