---
name: triage-cpan-tests
description: Classify failing CPAN perl_test targets in the Bazel sandbox and resolve them with patches or manual_tests overrides.
---

# Triage CPAN Sandbox Test Failures

When a CPAN distribution builds but `perl_test` targets fail in the Bazel sandbox:

1. **Prefer patches over `manual_tests`**: If a test fails due to a minor sandbox/path/toolchain assumption, create a patch in `patches/` and configure:
   ```python
   cpan.override(
       distribution = "<Dist>",
       patches = ["//patches:<fix>.patch"],
   )
   ```
2. **Mark impure tests as `manual_tests`**: If a test requires live network access, external daemons, or author-only release checks, mark only the specific test target:
   ```python
   cpan.override(
       distribution = "<Dist>",
       manual_tests = ["test_t_network_test"],
   )
   ```
