# Agent Guidelines for rules_cpan3

Welcome to the `rules_cpan3` repository. This file defines repository conventions, coding standards, build and test procedures, and AI agent workflows.

## Gitignored Local Configuration
Local configurations, developer overrides, or machine-specific notes should be placed in `agents.local.md`, which is ignored by git.
If `agents.local.md` is present, agents MUST read and follow its contents as part of their instructions.

<!-- include: agents.local.md -->

## Bazel Invocation Protocol
Whenever invoking Bazel commands (`build`, `test`, `run`, `cquery`, `query`, etc.):
1. Generate an invocation ID:
   ```bash
   INVOCATION_ID=$(uuidgen)
   ```
2. Print it out:
   ```bash
   echo "Invocation ID: ${INVOCATION_ID}"
   ```
3. Pass `--invocation_id=${INVOCATION_ID}` immediately after the command:
   ```bash
   bazel <command> --invocation_id=${INVOCATION_ID} <args>
   ```

## Path Handling
- Always use relative paths relative to the repository workspace root.
- For tools executed via `bazel run`, reference files relative to `BUILD_WORKSPACE_DIRECTORY`.

## Branching & Pull Requests
- All PRs started from the `main-rules-foreign-cc` branch should aim to be merged into `main-rules-foreign-cc`.

## Bzlmod & Dependencies
- Strictly use Bzlmod (`MODULE.bazel`). No legacy `WORKSPACE` files.
- Native C/C++ third-party dependencies are ported into the local BCR registry at `registry` if not present in the upstream BCR.
- When creating or modifying BCR module ports in `registry/modules`, always use the `overlay/` directory to introduce new files (such as `BUILD.bazel`, headers, or configuration files) and list them under the `overlay` dictionary in `source.json`. Patch files (`patches/`) should ONLY be used to modify existing upstream files when needed, never to introduce new files.

## CPAN Lockfiles
- **Never Modify Lockfiles Directly**: Lockfiles (`cpan.lock.json`) must NEVER be edited manually or patched directly.
- **Always Regenerate via Resolver**: When dependencies or test dependencies change, update the corresponding `deps.txt` (or resolver logic) and regenerate the lockfile using the resolver tool:
  ```bash
  INVOCATION_ID=$(uuidgen)
  echo "Invocation ID: ${INVOCATION_ID}"
  bazel run --invocation_id=${INVOCATION_ID} //cpan/tools/resolver:resolver -- --input <path/to/deps.txt> --output <path/to/cpan.lock.json>
  ```
- **Regenerate All Lockfiles on Generator Changes**: When changes are made to the lock generators (`cpan/tools/resolver`), **all** `cpan.lock.json` files in the repository (`tests/cpan.lock.json`, `e2e/smoke/cpan.lock.json`, `e2e/pakket/cpan.lock.json`, `e2e/deps_txt/cpan.lock.json`) must be regenerated.

## Test Patches & Manual Tests
- **Prefer Patches Over Manual Tests**: If there's an easy fix for a test, a patch is preferred over marking tests as manual.
- **Shared E2E Patches**: Place patch files in `e2e/patches` and symlink them into the needed e2e workspace (`e2e/<workspace>/patches -> ../patches`). Configure them via the module extension's `cpan.override(distribution = "...", patches = ["//patches:..."])`.

## Coding Conventions
- **Early Termination & Control Flow**: Always prefer methods and functions structured with early termination (guard clauses, early `return`, `continue`, or `break`) instead of deeply nested conditionals (`if/else`). Factor complex loop bodies or multi-step inspection logic into dedicated helper functions.

## Pre-commit Verification
- Always run `pre-commit run --all-files` before each commit to verify and enforce formatting (Buildifier), script executable permissions, trailing whitespace, and file endings.
