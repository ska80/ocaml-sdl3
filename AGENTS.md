# Implementation guide

Do not commit without approval. Leave changes unstaged for the owner to review and stage.

- Read the installed SDL3 headers before you bind a function.
- Keep native handles abstract and release them explicitly on the main thread.
- Match SDL ownership rules. Release child handles before their parents.
- Use `Sdl3.Error` for SDL failures and `Invalid_argument` for binding misuse.
- Root OCaml values across C allocations. Do not call SDL from garbage collector finalizers.
- Keep C field and constructor order in sync with OCaml types.
- Keep each add-on independent. Do not make `sdl3` link to any add-on.
- Use the Dune executable on `PATH`. Manage the project toolchain and dependencies with `dune.lock`,
  not Opam.
- Add tests for new APIs. Run `dune build @install` and `dune runtest`.
- After implementing changes, format all new or modified project source files, including tests,
  examples, and benchmarks, before running final checks or committing. Use `ocamlformat --inplace`
  for `.ml` and `.mli` files and `clang-format -i` for C source and header files, with the
  repository's `.ocamlformat` and `.clang-format` configurations. Use the appropriate formatter for
  other source languages. Do not format generated files or vendored sources.

## Pre-stable API

- Remove redundant APIs before the first stable release instead of keeping deprecation wrappers.
  Update in-tree callers, examples, tests, and documentation in the same change.
- Make copies and other expensive operations explicit in their names and contracts. Do not hide a
  snapshot in a routine getter.
- Keep distinct ownership and lifetime choices when both are useful.
