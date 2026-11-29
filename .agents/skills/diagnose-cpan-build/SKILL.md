---
name: diagnose-cpan-build
description: Diagnose failing CPAN distribution builds in rules_cpan and generate the appropriate cpan.override(...) stanza in MODULE.bazel.
---

# Diagnose CPAN Build Failures

When `bazel build` fails on a CPAN distribution target (`@cpan//:<dist>`), inspect the compiler/configure error and map it to the matching `cpan.override(...)` pattern in `MODULE.bazel`:

1. **Missing C/C++ headers or libraries** (`fatal error: *.h: No such file or directory`, `No library found for -l*`):
   - Check if the library is in `MODULE.bazel` or the local BCR registry (`registry/modules/`).
   - Add `cc_deps = ["@<lib>"]` to `cpan.override(distribution = "<Dist>", ...)`.
2. **Bundled C library conflicts** (e.g., `Compress-Zstd`, `YAML-LibYAML`, `Compress-Raw-Zlib`):
   - Exclude the bundled C sources with `exclude_srcs = ["<dir>/**"]` and pass `configure_args` / `env` to link against `cc_deps`.
3. **Missing CLI config or build tools** (`Can't exec "*-config"`, `Need 'cmake'`, `pkg-config` not found):
   - Inject the executable target via `tools = ["@<repo>//:<tool>"]` (or add `PkgConfig` to `configure_deps`).
4. **Missing configure/build Perl modules** (`Can't locate Module/Build.pm`, `Module/Build/Tiny.pm`, `ExtUtils/PkgConfig.pm`):
   - Add `configure_deps = ["Module-Build"]` (or `"Module-Build-Tiny"`, `"ExtUtils-PkgConfig"`).
5. **Compiler flags / probe overrides** (`-Wnarrowing`, `CURSES_*`, `LDFLAGS`):
   - Pass environment variables via `env = {"CXXFLAGS": "-Wno-narrowing"}` or `LDFLAGS`.
