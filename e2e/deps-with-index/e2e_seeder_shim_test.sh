#!/usr/bin/env bash
set -euo pipefail

# Locate tools from runfiles
GENERATE_BUILD="$(find -L "${TEST_SRCDIR}" -name generate_build -type f -executable | head -n 1)"
SHIM_LIB="$(find -L "${TEST_SRCDIR}" -path '*/cpan/tools/shim/lib' -type d | head -n 1)"
SHIM_BIN="$(find -L "${TEST_SRCDIR}" -path '*/cpan/tools/shim/bin' -type d | head -n 1)"

if [[ -z "${GENERATE_BUILD}" || -z "${SHIM_LIB}" || -z "${SHIM_BIN}" ]]; then
  echo "ERROR: Could not locate required tools in runfiles" >&2
  exit 1
fi

TMPDIR="$(mktemp -d)"
trap 'rm -rf "${TMPDIR}"' EXIT

# 1. Run Perl shim against a sample Makefile.PL
mkdir -p "${TMPDIR}/src"
cat > "${TMPDIR}/src/Makefile.PL" <<'EOF'
use strict;
use warnings;
use ExtUtils::MakeMaker;
WriteMakefile(
    NAME    => 'Algorithm::Diff',
    VERSION => '1.201',
);
EOF

PERL5LIB="${SHIM_LIB}" \
PATH="${SHIM_BIN}:${PATH}" \
CPAN_SHIM_OUT="${TMPDIR}/shim_out.json" \
perl "${TMPDIR}/src/Makefile.PL"

test -f "${TMPDIR}/shim_out.json"
grep -q 'Algorithm::Diff' "${TMPDIR}/shim_out.json"

# 4. Run generate_build (Stage 2)
"${GENERATE_BUILD}" \
  --dist=Algorithm-Diff \
  --out="${TMPDIR}/cpan-index/dists/Algorithm-Diff/BUILD.bazel" \
  --requested

grep -q 'name = "dist"' "${TMPDIR}/cpan-index/dists/Algorithm-Diff/BUILD.bazel"
grep -q 'name = "test"' "${TMPDIR}/cpan-index/dists/Algorithm-Diff/BUILD.bazel"
grep -q 'name = "update"' "${TMPDIR}/cpan-index/dists/Algorithm-Diff/BUILD.bazel"

echo "PASS: e2e seeder + shim + generate_build pipeline verified"
