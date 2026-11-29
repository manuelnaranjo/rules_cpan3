---
name: manage-cpan-deps
description: Add, remove, or update CPAN dependencies in deps.txt and regenerate cpan.lock.json using the rules_cpan resolver.
---

# Manage CPAN Dependencies

Never edit `cpan.lock.json` manually. Always update `deps.txt` and regenerate the lockfile:

1. Add or update the distribution in `deps.txt` (e.g., `AWS-S3 2.00`).
2. Regenerate `cpan.lock.json` using the resolver:
   ```bash
   INVOCATION_ID=$(uuidgen)
   echo "Invocation ID: ${INVOCATION_ID}"
   bazel run --invocation_id=${INVOCATION_ID} @rules_cpan//cpan/tools/resolver:resolver -- \
     --input <path/to/deps.txt> --output <path/to/cpan.lock.json>
   ```
3. If `Makefile.PL` or `Build.PL` fails due to undeclared `configure_requires` or `test_requires`, add `configure_deps` or `test_deps` in `cpan.override(...)` in `MODULE.bazel`.
4. Reference the distribution in `BUILD.bazel` via `@cpan//:<Distribution-Name>`.
