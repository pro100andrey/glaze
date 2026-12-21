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

- Run verification through `xtask`:
  - `dart run tool/xtask.dart check` — validates `xtask.yaml`, checks formatting, runs `dart analyze --fatal-infos`, and runs the test suite.
  - `dart run tool/xtask.dart bench` — compiles and runs the AOT throughput benchmark and the VM Service allocation check.
- `glaze` is pure Dart with **zero runtime dependencies** (`pubspec.yaml` has no `dependencies:` section).
- **Zero `RegExp` in `lib/`**: every scanner, number parser, directive matcher, and shebang parser uses direct code-unit loops.
- **Portable 30-bit bitwise math**: never shift by 32 or more bits in code that must run under `dart2js` / `dart2wasm` as well as the Dart VM and AOT.
- Every public API member requires a doc comment (`public_member_api_docs: true`).
