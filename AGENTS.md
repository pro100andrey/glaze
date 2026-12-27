<!-- tm -->
## Work is tracked in tm

Tasks, the plan and its state live in tm — not in markdown and not in the
harness's todo list. This checkout's project is the one `.tm/project.yaml`
names; `tm` finds its store through the machine's registry, `~/.tm/tm.yaml`.

- Where work stands and where the last session stopped: `project_status`
  first, not the git log.
- A task is claimed before the first edit (`task_start`) and handed over with
  `task_done`; what may be taken next is `get_active_front`.
- Where the tm MCP server only reads (under OpenCode, agy, pi and Kimi), the
  tracker is changed in the shell, whose commands carry the session:
  `tm task start <alias|id>`, `tm task done <alias|id>`.
- How any of it is done: the tm skills — `tm-implement`, `tm-plan`,
  `tm-review`, `tm-fleet`, `tm-memory`, `tm-consolidate`, `tm-docs`, and `tm`
  where none of them fits.

Written by `tm setup` and rewritten whole by its next run; the repository's
own rules and checks belong outside these markers.
<!-- /tm -->

## Repository Checks and Rules

- This repository is a Dart pub workspace containing:
  - `packages/glaze` — pure Dart core with **zero runtime dependencies** (`packages/glaze/pubspec.yaml` has no `dependencies:` section). Consumer API lives in `package:glaze/glaze.dart`; lexer authoring API lives in `package:glaze/lexer.dart`.
  - `packages/glaze_flutter` — Flutter companion package (themes via `theme_extensions_builder`, `GlazeSpanBuilder`, controllers, widgets, and render primitives). Consumer widgets live in `package:glaze_flutter/glaze_flutter.dart`; low-level `RenderGlaze*` classes live in `package:glaze_flutter/rendering.dart`. Its `lib` imports no design library (`material_ui`, `cupertino_ui`); tests may.
  - `packages/glaze_material` — what needs `material_ui`: `GlazeCodeField` (a `GlazeCodeFieldShell` of `glaze_flutter` with a `TextField`), `GlazeMaterial`, `GlazeThemeExtension`. It exports `glaze_flutter` and imports no file under the `src` directory of another package.
- Run `flutter pub get` at the root of a new git worktree before anything else. Without its own `.dart_tool`, a worktree under `.claude/worktrees` takes the packages of the main checkout: the analyzer reports new members as undefined, and tests can pass on code that is not the worktree's.
- Run verification through `xtask` from the repository root:
  - `dart run tool/xtask.dart check` — validates `xtask.yaml`, checks formatting, runs `dart analyze --fatal-infos`, and runs the test suites of `packages/glaze`, `packages/glaze_flutter` and `packages/glaze_material`.
  - `dart run tool/xtask.dart bench` — compiles and runs the AOT throughput benchmark and the VM Service allocation check for `packages/glaze`, plus `packages/glaze_flutter/benchmark/flutter_benchmark.dart` and `packages/glaze_material/benchmark/field_benchmark.dart`.
  - `dart run tool/xtask.dart compare` — counts instructions per highlighted line with `perf stat` (Linux) for the checkout and for `glaze` 0.1.0 from pub.dev, and fails when a case is above 1.02.
- **Zero `RegExp` in `lib/`**: every scanner, number parser, directive matcher, shebang parser, search, and word classifier in `packages/*/lib/` uses direct code-unit loops.
- **Portable 30-bit bitwise math**: never shift by 32 or more bits in code that must run under `dart2js` / `dart2wasm` as well as the Dart VM and AOT.
- Every public API member requires a doc comment (`public_member_api_docs: true`).
