# glaze

Extreme-performance, zero-allocation pure Dart syntax highlighting.

- Zero runtime dependencies; works across Dart VM, AOT, Wasm, and JavaScript.
- Packed 32-bit token tape (`(end << 8) | kind.index`) with implicit plain tail.
- Hash-consed 30-bit `StateTable` supporting nested and suspended guest languages.
- Dual engine over one set of stateless lexers: lazy incremental `Highlighter` with ping-pong slab arenas and flat 3-array `Highlighted` snapshots for isolate transfer.
- Verification via `dart run tool/xtask.dart check` and `dart run tool/xtask.dart bench`.
