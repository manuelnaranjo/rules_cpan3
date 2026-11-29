---
name: bridge-bcr-native-tool
description: Expose a *-config CLI binary or .pc file from a BCR C/C++ module and inject it into rules_cpan via cpan.override(tools = [...]).
---

# Bridge BCR Native Tools for CPAN

Many Perl XS and `Alien::*` distributions invoke a `*-config` binary (e.g. `xml2-config`, `krb5-config`, `curl-config`, `mysql_config`) that upstream BCR modules do not build by default.

1. Create a `single_version_override` patch for the BCR module (e.g. `bazel/patches/<lib>-<tool>.patch`) that adds a minimal `cc_binary` printing `--version`, `--libs`, and `--cflags`.
2. Symlink the patch into your workspace `bazel/patches/` if using an e2e workspace and register `single_version_override(module_name = "<lib>", patch_strip = 1, patches = ["//bazel/patches:<patch>"])` in `MODULE.bazel`.
3. Inject both the library and tool into `cpan.override`:
   ```python
   cpan.override(
       cc_deps = ["@<lib>"],
       distribution = "<Dist>",
       tools = ["@<lib>//:<tool>"],
   )
   ```
