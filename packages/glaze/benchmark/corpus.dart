/// Source chunks that the benchmarks repeat into their workloads.
library;

/// The first [lines] lines of [chunk] repeated.
String repeatToLines(String chunk, int lines) {
  final chunkLines = '\n'.allMatches(chunk).length;
  final repeats = (lines + chunkLines - 1) ~/ chunkLines;
  final buf = StringBuffer();
  for (var i = 0; i < repeats; i++) {
    buf.write(chunk);
  }
  final all = buf.toString().split('\n');
  return all.take(lines).join('\n');
}

/// GraphQL.
const graphqlChunk = '''
type Item implements Node {
  id: ID!
  title: String @deprecated(reason: "no")
  tags(first: Int = 10): [String!]!
}

''';

/// Makefile.
const makeChunk = r'''
build/%.o: src/%.c | build
	$(CC) $(CFLAGS) -c $< -o $@

FLAGS := -O2 -Wall
''';

/// Dart.
const dartChunk = r'''
/// Computes a rolling hash over [data] with zero allocations.
final class DemoService {
  /// Creates a service with [limit].
  const DemoService(this.limit);

  /// Maximum entries retained.
  final int limit;

  int compute(List<int> data) {
    var acc = 0;
    for (var i = 0; i < data.length; i++) {
      final value = data[i] + 1_000;
      acc = (acc * 31 + value) & 0x3FFFFFFF;
    }
    return acc;
  }

  String describe(String name) => 'service=$name limit=${limit * 2}';
}
''';

/// TypeScript with JSX.
const tsChunk = r'''
/** Formats a user badge for the UI. */
export interface UserBadgeProps {
  readonly id: number;
  readonly label: string;
}

export const UserBadge = ({ id, label }: UserBadgeProps) => {
  const slug = label.replace(/[\s_]+/g, '-');
  return <div data-id={id} className="badge">{`${slug}:${id}`}</div>;
};
''';

/// JSON.
const jsonChunk = r'''
{
  "name": "glaze-package",
  "version": "1.0.0",
  "metrics": {"lines": 12000, "ratio": 0.985, "hex": 0xFF},
  "flags": [true, false, null, "escaped\nvalue\u0041"]
}
''';

/// Markdown with fences.
const mdChunk = '''
# Section Header

Some **bold** and *italic* prose with `inline code` and <https://example.com>.

```dart
final x = 42;
/// Embedded Dart doc comment
int add(int a, int b) => a + b;
```

```json
{"ok": true, "count": 123}
```
''';

/// Python.
const pyChunk = '''
from dataclasses import dataclass

@dataclass
class UserRecord:
    """Represents a user record."""
    user_id: int
    name: str

def format_user(record: UserRecord, active: bool = True) -> str:
    tag = "on" if active else "off"
    return f"{record.user_id}:{record.name}:{tag}"
''';

/// Rust.
const rustChunk = '''
/// Computes the next hash bucket for `key`.
pub fn hash_bucket(key: u64, capacity: usize) -> usize {
    let mixed = key.wrapping_mul(0x9E37_79B9_7F4A_7C15);
    (mixed as usize) % capacity.max(1)
}

pub struct Bucket<T> {
    pub items: Vec<T>,
}
''';

/// HTML.
const htmlChunk = '''
<section class="card" data-id="42">
  <h2 class="title">Summary</h2>
  <p>Render <a href="https://example.com" class="link">fast code</a> cleanly.</p>
  <div class="badge" data-state="ok">ready</div>
</section>
''';

/// CSS.
const cssChunk = '''
/* Card layout. */
@media (min-width: 640px) {
  .card > h2::after {
    content: "new";
    color: #3a7bd5;
    margin: 0 0 1.5rem -4px;
    width: calc(100% - 2em) !important;
  }
}

:root { --gap: 8px; }
''';
