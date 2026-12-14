#!/usr/bin/env perl
use strict;
use warnings;
use File::Find;

# Signal sharding support to Bazel if requested.
if (my $status_file = $ENV{TEST_SHARD_STATUS_FILE}) {
    if (open my $fh, '>', $status_file) {
        close $fh;
    }
}

my @tests;
my @prove_args;
my $dist_root;
my $parsing_opts = 1;

for my $arg (@ARGV) {
    if ($parsing_opts && $arg eq '--') {
        $parsing_opts = 0;
        next;
    }
    if ($parsing_opts && $arg =~ /^--dist-root=(.+)$/) {
        $dist_root = $1;
        next;
    }
    if ($parsing_opts && $arg =~ /^-/) {
        push @prove_args, $arg;
    } else {
        push @tests, $arg;
    }
}

# If running in Bazel runfiles and --dist-root was given, chdir into it.
if ($dist_root && !-d 't') {
    my @bases = grep { defined && -d $_ } ($ENV{TEST_SRCDIR}, '.');
    ROOT_SEARCH:
    for my $base (@bases) {
        if (-d "$base/$dist_root") {
            chdir "$base/$dist_root" or die "Cannot chdir to $base/$dist_root: $!";
            last ROOT_SEARCH;
        }
        opendir(my $dh, $base) or next;
        while (my $entry = readdir($dh)) {
            next if $entry =~ /^\./;
            my $cand = "$base/$entry/$dist_root";
            if (-d $cand) {
                chdir $cand or die "Cannot chdir to $cand: $!";
                closedir($dh);
                last ROOT_SEARCH;
            }
        }
        closedir($dh);
    }
}

# If no explicit test files were passed, discover *.t under t/.
if (!@tests && -d 't') {
    find(
        sub {
            return unless -f $_ && /\.t$/;
            push @tests, $File::Find::name;
        },
        't'
    );
}

@tests = sort @tests;

if (!@tests) {
    print "No .t test files found; nothing to run.\n";
    exit 0;
}

# Apply Bazel test sharding if enabled.
my $total_shards = defined $ENV{TEST_TOTAL_SHARDS} ? int($ENV{TEST_TOTAL_SHARDS}) : 1;
my $shard_index  = defined $ENV{TEST_SHARD_INDEX}  ? int($ENV{TEST_SHARD_INDEX})  : 0;

if ($total_shards > 1) {
    my @sharded;
    for my $i (0 .. $#tests) {
        if (($i % $total_shards) == $shard_index) {
            push @sharded, $tests[$i];
        }
    }
    @tests = @sharded;
    print "Bazel shard $shard_index/$total_shards: running " . scalar(@tests) . " test file(s)\n";
}

if (!@tests) {
    exit 0;
}

my @inc_args = map { "-I$_" } grep { -d $_ } ('lib', 'blib/lib', 'blib/arch');
if (glob('*.pm')) {
    push @inc_args, '-I.';
}

# Add compiled cpan_dist build/lib/perl5 (and arch subdirs) plus raw lib/ dirs from Bazel runfiles.
if (my $srcdir = $ENV{TEST_SRCDIR}) {
    my %seen_inc;
    for my $existing (grep { -d $_ } ('lib', 'blib/lib', 'blib/arch')) {
        $seen_inc{$existing} = 1;
    }

    my @built_inc;
    my @built_lib_dirs;
    if (opendir(my $mdh, "$srcdir/_main/dists")) {
        for my $dist (sort readdir($mdh)) {
            next if $dist =~ /^\./;
            my $dist_dir = "$srcdir/_main/dists/$dist";
            if (-d "$dist_dir/auto" && !$seen_inc{$dist_dir}++) {
                push @built_inc, "-I$dist_dir";
            }
            my $native_lib = "$dist_dir/build/lib";
            if (-d $native_lib) {
                push @built_lib_dirs, $native_lib;
            }
            my $perl5_dir = "$dist_dir/build/lib/perl5";
            next unless -d $perl5_dir;
            if (!$seen_inc{$perl5_dir}++) {
                push @built_inc, "-I$perl5_dir";
            }
            if (opendir(my $adh, $perl5_dir)) {
                for my $arch (sort readdir($adh)) {
                    next if $arch =~ /^\./;
                    my $arch_dir = "$perl5_dir/$arch";
                    if (-d $arch_dir && -d "$arch_dir/auto" && !$seen_inc{$arch_dir}++) {
                        push @built_inc, "-I$arch_dir";
                    }
                }
                closedir($adh);
            }
        }
        closedir($mdh);
    }
    unshift @inc_args, @built_inc;
    if (@built_lib_dirs) {
        my $joined = join(':', @built_lib_dirs);
        $ENV{LD_LIBRARY_PATH}   = $ENV{LD_LIBRARY_PATH}   ? "$joined:$ENV{LD_LIBRARY_PATH}"   : $joined;
        $ENV{DYLD_LIBRARY_PATH} = $ENV{DYLD_LIBRARY_PATH} ? "$joined:$ENV{DYLD_LIBRARY_PATH}" : $joined;
    }

    if (opendir(my $dh, $srcdir)) {
        for my $entry (sort readdir($dh)) {
            next if $entry =~ /^\./;
            my $repo_dir = "$srcdir/$entry";
            next unless -d $repo_dir;

            # Direct layout (with strip_prefix): <repo>/lib
            for my $sub ('lib', 'blib/lib', 'blib/arch') {
                my $cand = "$repo_dir/$sub";
                if (-d $cand && !$seen_inc{$cand}++) {
                    push @inc_args, "-I$cand";
                }
            }

            # Nested tarball layout (without strip_prefix): <repo>/<Dist-ver>/lib
            if (opendir(my $sdh, $repo_dir)) {
                for my $subentry (sort readdir($sdh)) {
                    next if $subentry =~ /^\./;
                    my $sub_dir = "$repo_dir/$subentry";
                    next unless -d $sub_dir;
                    for my $sub ('lib', 'blib/lib', 'blib/arch') {
                        my $cand = "$sub_dir/$sub";
                        if (-d $cand && !$seen_inc{$cand}++) {
                            push @inc_args, "-I$cand";
                        }
                    }
                }
                closedir($sdh);
            }
        }
        closedir($dh);
    }
}

my @args = (@inc_args, @prove_args, @tests);

if (eval { require App::Prove; 1 }) {
    my $app = App::Prove->new;
    $app->process_args(@args);
    exit($app->run ? 0 : 1);
}

my @cmd = ('prove', @args);
exec @cmd or die "Failed to exec prove: $!";
