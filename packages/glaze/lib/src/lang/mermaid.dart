/// Mermaid diagram language definition and lexer.
library;

import 'dart:typed_data';

import '../kernel/ascii.dart';
import '../kernel/char_table.dart';
import '../kernel/editing.dart';
import '../kernel/language.dart';
import '../kernel/scanner.dart';
import '../kernel/state_table.dart';
import '../kernel/token.dart';
import '../kernel/word_table.dart';
import 'yaml.dart';

/// Mermaid diagrams (`sequenceDiagram`, `flowchart`, `graph`, `classDiagram`,
/// `stateDiagram-v2`, `erDiagram`, `gantt`, `pie`, `gitGraph`, `journey`,
/// `mindmap`, `timeline`, `xychart-beta`, C4, and others): YAML front matter,
/// `%%` comments, `%%{...}%%` directives, arrows with activation markers,
/// prose message/block labels, `@{...}` configs, inline HTML tags, and
/// `#entity;` escapes.
const mermaidLanguage = Language(
  name: 'mermaid',
  aliases: ['mmd'],
  extensions: ['mmd', 'mermaid'],
  editing: EditingData(
    lineComment: '%%',
    quotes: '"',
  ),
  lexer: _MermaidLexer(),
);

const _frontMatter = 1;
const _directive = 2;
const _string = 3; // flags: 1 for "`...`" markdown string

const _diagramBit = 1;
const _kwBit = 2;
const _proseKwBit = 4;
const _actorKwBit = 8;
const _constBit = 16;
const _fnBit = 32;

const RawEmbedExit _frontMatterEnd = _FrontMatterEnd();

final _words = WordTable.combine([
  (
    const [
      'sequenceDiagram',
      'flowchart',
      'graph',
      'classDiagram',
      'classDiagram-v2',
      'stateDiagram',
      'stateDiagram-v2',
      'erDiagram',
      'gantt',
      'pie',
      'gitGraph',
      'journey',
      'mindmap',
      'timeline',
      'quadrantChart',
      'requirementDiagram',
      'xychart-beta',
      'sankey-beta',
      'block-beta',
      'packet-beta',
      'kanban',
      'architecture-beta',
      'zenuml',
      'C4Context',
      'C4Container',
      'C4Component',
      'C4Dynamic',
      'C4Deployment',
    ],
    _diagramBit,
  ),
  (
    const [
      'participant',
      'actor',
      'activate',
      'deactivate',
      'destroy',
      'as',
    ],
    _actorKwBit,
  ),
  (
    const [
      'create',
      'box',
      'end',
      'Note',
      'note',
      'left',
      'right',
      'over',
      'of',
      'rect',
      'autonumber',
      'link',
      'links',
      'properties',
      'details',
      'subgraph',
      'direction',
      'style',
      'linkStyle',
      'classDef',
      'class',
      'click',
      'call',
      'href',
      'callback',
      'state',
      'dateFormat',
      'axisFormat',
      'tickInterval',
      'excludes',
      'includes',
      'todayMarker',
      'weekday',
      'done',
      'active',
      'crit',
      'milestone',
      'after',
      'branch',
      'checkout',
      'commit',
      'cherry-pick',
      'merge',
      'tag',
      'type',
      'showData',
      'x-axis',
      'y-axis',
      'bar',
      'line',
      'Person',
      'Person_Ext',
      'System',
      'System_Ext',
      'SystemDb',
      'SystemQueue',
      'Container',
      'ContainerDb',
      'ContainerQueue',
      'Component',
      'Boundary',
      'Enterprise_Boundary',
      'System_Boundary',
      'Container_Boundary',
      'Rel',
      'BiRel',
      'Rel_U',
      'Rel_D',
      'Rel_L',
      'Rel_R',
    ],
    _kwBit,
  ),
  (
    const [
      'loop',
      'alt',
      'else',
      'opt',
      'par',
      'and',
      'critical',
      'option',
      'break',
      'title',
      'section',
      'accTitle',
      'accDescr',
    ],
    _proseKwBit,
  ),
  (
    const [
      'TB',
      'TD',
      'BT',
      'RL',
      'LR',
      'true',
      'false',
      'null',
      'transparent',
    ],
    _constBit,
  ),
  (const ['rgb', 'rgba', 'hsl', 'hsla'], _fnBit),
]);

final Uint8List _mermaidIdent = _buildIdentTable();

Uint8List _buildIdentTable() {
  final table = Uint8List(128);
  for (var c = 0; c < 128; c++) {
    if ((asciiFlags[c] & charIdentPart) != 0 || c == chMinus) {
      table[c] = 1;
    }
  }
  return table;
}

final class _FrontMatterEnd extends RawEmbedExit {
  const _FrontMatterEnd();

  @override
  int findExit(TokenScanner s, int from, int limit, LexStateNode hostFrame) =>
      from == 0 &&
          (_isFrontMatterMark(s, '---') || _isFrontMatterMark(s, '...'))
      ? 0
      : limit;
}

bool _isFrontMatterMark(TokenScanner s, String mark) {
  if (!s.startsWithAt(mark, 0)) {
    return false;
  }
  final len = s.length;
  for (var i = mark.length; i < len; i++) {
    if (!isBlankUnit(s.unitAt(i))) {
      return false;
    }
  }
  return true;
}

final class _MermaidLexer extends Lexer {
  const _MermaidLexer();

  @override
  StateId skipLine(TokenScanner s, StateId state) {
    if (state.isRoot &&
        !s.isBalancedGuest &&
        !(s.isFirstLine && s.startsWithAt('---', 0)) &&
        s.scanUntil2(chDoubleQuote, chPercent) >= s.length) {
      return StateId.root;
    }
    return lexLine(s, state);
  }

  @override
  StateId lexLine(TokenScanner s, StateId state) {
    var frame = s.states[state];
    if (frame == null && s.isFirstLine && _isFrontMatterMark(s, '---')) {
      s.emitRest(TokenKind.punctuation);
      return s.states.state(_frontMatter);
    }
    if (s.atEnd && frame?.mode == _frontMatter) {
      frame = _frontMatterBody(s, frame!);
    }
    var expectActor = false;
    var braceDepth = 0;
    while (!s.atEnd) {
      if (frame != null) {
        switch (frame.mode) {
          case _frontMatter:
            frame = _frontMatterBody(s, frame);
            continue;
          case _directive:
            frame = _directiveBody(s, frame);
            continue;
          case _string:
            frame = _stringBody(s, frame);
            continue;
        }
      }
      final c = s.current;
      if (isBlankUnit(c)) {
        s.emit(TokenKind.plain, s.skipBlanks());
      } else if (c == chPercent && s.peek(1) == chPercent) {
        if (s.peek(2) == chOpenBrace) {
          s.emitLength(TokenKind.annotation, 3);
          frame = _directiveBody(s, s.states.node(_directive));
        } else {
          s.emitRest(TokenKind.comment);
          break;
        }
      } else if (c == chDoubleQuote) {
        final mdString = s.peek(1) == chBacktick;
        final openLen = mdString ? 2 : 1;
        s.emitLength(TokenKind.string, openLen);
        frame = _stringBody(
          s,
          s.states.node(_string, flags: mdString ? 1 : 0, parent: frame),
        );
      } else if (c == chAt && s.peek(1) == chOpenBrace) {
        s
          ..emitLength(TokenKind.annotation, 1)
          ..emitLength(TokenKind.punctuation, 1);
        braceDepth++;
      } else if (c == chOpenBrace) {
        if (s.peek(1) == chOpenBrace) {
          s.emitLength(TokenKind.punctuation, 2);
        } else {
          s.emitLength(TokenKind.punctuation, 1);
          if (braceDepth > 0) {
            braceDepth++;
          }
        }
      } else if (c == chCloseBrace) {
        final erArrow = braceDepth == 0 ? _erArrow(s) : 0;
        if (erArrow > 0) {
          s.emitLength(TokenKind.operator, erArrow);
          expectActor = true;
        } else if (s.peek(1) == chCloseBrace && braceDepth == 0) {
          s.emitLength(TokenKind.punctuation, 2);
        } else {
          s.emitLength(TokenKind.punctuation, 1);
          if (braceDepth > 0) {
            braceDepth--;
          }
        }
      } else if (c == chColon) {
        if (s.startsWith(':::')) {
          s.emitLength(TokenKind.annotation, 3);
          final end = _scanMermaidWord(s, s.pos);
          if (end > s.pos) {
            s.emit(TokenKind.annotation, end);
          }
        } else if (braceDepth > 0) {
          s.emitLength(TokenKind.punctuation, 1);
        } else {
          final after = s.skipBlanks(s.pos + 1);
          s.emitLength(TokenKind.punctuation, 1);
          // Leave `links Alice: { ... }` to normal token scanning.
          if (after < s.length && s.unitAt(after) != chOpenBrace) {
            _emitProseTail(s, s.pos);
          }
        }
        expectActor = false;
      } else if (c == chHash) {
        final hexEnd = s.scanFlags(charHex, s.pos + 1);
        if (hexEnd > s.pos + 1 &&
            (hexEnd == s.length ||
                !isIdentPartUnit(s.unitAt(hexEnd)) &&
                    s.unitAt(hexEnd) != chSemicolon)) {
          s.emit(TokenKind.constant, hexEnd);
        } else {
          s.emitLength(TokenKind.punctuation, 1);
        }
      } else if (c == chLess && s.peek(1) == chLess) {
        final arrow = _sequenceOrClassArrow(s);
        if (arrow > 0) {
          s.emitLength(TokenKind.operator, arrow);
          expectActor = true;
        } else {
          final close = s.indexFrom('>>', s.pos + 2);
          s.emit(
            close >= 0 ? TokenKind.annotation : TokenKind.operator,
            close >= 0 ? close + 2 : s.pos + 2,
          );
          expectActor = false;
        }
      } else if (c == chBar && braceDepth == 0) {
        final erArrow = _erArrow(s);
        if (erArrow > 0) {
          s.emitLength(TokenKind.operator, erArrow);
          expectActor = true;
        } else {
          final close = s.indexOfChar(chBar, s.pos + 1);
          if (close > s.pos) {
            s.emitLength(TokenKind.punctuation, 1);
            _emitLabelRange(s, close);
            s.emitLength(TokenKind.punctuation, 1);
          } else {
            s.emitLength(TokenKind.punctuation, 1);
          }
        }
      } else if (c == chOpenBracket) {
        _nodeShape(s);
      } else if (c == chMinus ||
          c == chEquals ||
          c == chDot ||
          c == chStar ||
          c == chTilde ||
          c == chPlus) {
        final arrow = _sequenceOrClassArrow(s);
        if (arrow > 0) {
          s.emitLength(TokenKind.operator, arrow);
          expectActor = true;
        } else if (c == chMinus && isDigitUnit(s.peek(1))) {
          s
            ..emitLength(TokenKind.number, 1)
            ..emit(TokenKind.number, s.numberEnd());
        } else if (c == chDot && isDigitUnit(s.peek(1))) {
          s.emit(TokenKind.number, s.numberEnd());
        } else {
          s.emitLength(TokenKind.operator, 1);
        }
      } else if (isDigitUnit(c)) {
        s.emit(TokenKind.number, s.numberEnd());
      } else if (isIdentStartUnit(c)) {
        final start = s.pos;
        final end = _scanKeywordOrIdent(s, start);
        final tag = s.lookupRange(_words, start, end);
        final erLen = _erArrowAt(s, start);
        if (erLen > 0) {
          s.emitLength(TokenKind.operator, erLen);
          expectActor = false;
        } else if (braceDepth > 0) {
          final after = s.skipBlanks(end);
          if (after < s.length && s.unitAt(after) == chColon) {
            s.emit(TokenKind.key, end);
          } else if ((tag & _constBit) != 0) {
            s.emit(TokenKind.constant, end);
          } else {
            s.emit(TokenKind.plain, end);
          }
        } else if ((tag & _diagramBit) != 0) {
          s.emit(TokenKind.keyword, end);
          expectActor = false;
        } else if ((tag & _proseKwBit) != 0) {
          s.emit(TokenKind.keyword, end);
          expectActor = false;
          final after = s.skipBlanks(end);
          if (after < s.length &&
              !(s.unitAt(after) == chPercent &&
                  s.unitAt(after + 1) == chPercent)) {
            if (s.unitAt(after) == chColon) {
              s
                ..emit(TokenKind.plain, after)
                ..emitLength(TokenKind.punctuation, 1);
            }
            _emitProseTail(s, s.pos);
          }
        } else if ((tag & _actorKwBit) != 0) {
          s.emit(TokenKind.keyword, end);
          expectActor = true;
        } else if ((tag & _kwBit) != 0) {
          s.emit(TokenKind.keyword, end);
          expectActor = false;
        } else if ((tag & _constBit) != 0) {
          s.emit(TokenKind.constant, end);
          expectActor = false;
        } else if ((tag & _fnBit) != 0 &&
            s.unitAt(s.skipBlanks(end)) == chOpenParen) {
          s.emit(TokenKind.function, end);
          expectActor = false;
        } else if ((s.unitAt(start) == 0x6F || s.unitAt(start) == 0x78) &&
            end == start + 1 &&
            _startsFlowConnector(s, start)) {
          final len = _sequenceOrClassArrow(s);
          s.emitLength(TokenKind.operator, len > 0 ? len : 1);
          expectActor = true;
        } else if (expectActor || _followedByArrow(s, end)) {
          s.emit(TokenKind.type, end);
          expectActor = false;
        } else {
          final after = s.skipBlanks(end);
          if (after < s.length && s.unitAt(after) == chColon) {
            s.emit(TokenKind.key, end);
          } else {
            s.emit(TokenKind.plain, end);
          }
          expectActor = false;
        }
      } else if (c == chOpenParen ||
          c == chCloseParen ||
          c == chCloseBracket ||
          c == chComma ||
          c == chSemicolon) {
        s.emitLength(TokenKind.punctuation, 1);
      } else {
        s.emit(TokenKind.plain, s.characterEnd(s.pos));
      }
    }
    return s.states.idOf(frame);
  }

  static LexStateNode? _frontMatterBody(TokenScanner s, LexStateNode frame) {
    final next = s.embed(yamlLanguage.lexer, frame, _frontMatterEnd);
    if (identical(next, frame.parent)) {
      s.emitRest(TokenKind.punctuation);
    }
    return next;
  }

  static LexStateNode? _directiveBody(TokenScanner s, LexStateNode frame) {
    final len = s.length;
    while (!s.atEnd) {
      final c = s.current;
      if (isBlankUnit(c)) {
        s.emit(TokenKind.plain, s.skipBlanks());
      } else if (c == chCloseBrace &&
          s.peek(1) == chPercent &&
          s.peek(2) == chPercent) {
        s.emitLength(TokenKind.annotation, 3);
        return frame.parent;
      } else if (c == chDoubleQuote || c == chQuote) {
        _inlineQuoted(s, c);
      } else if (isDigitUnit(c) || (c == chMinus && isDigitUnit(s.peek(1)))) {
        if (c == chMinus) {
          s.emitLength(TokenKind.number, 1);
        }
        s.emit(TokenKind.number, s.numberEnd());
      } else if (isIdentStartUnit(c)) {
        final start = s.pos;
        final end = _scanMermaidWord(s, start);
        final after = s.skipBlanks(end);
        if (after < len && s.unitAt(after) == chColon) {
          s.emit(TokenKind.key, end);
        } else if (s.isWord(start, end, 'true') ||
            s.isWord(start, end, 'false') ||
            s.isWord(start, end, 'null')) {
          s.emit(TokenKind.constant, end);
        } else {
          s.emit(TokenKind.plain, end);
        }
      } else if (c == chOpenBrace ||
          c == chCloseBrace ||
          c == chOpenBracket ||
          c == chCloseBracket ||
          c == chColon ||
          c == chComma) {
        s.emitLength(TokenKind.punctuation, 1);
      } else {
        s.emit(TokenKind.plain, s.characterEnd(s.pos));
      }
    }
    return frame;
  }

  static void _inlineQuoted(TokenScanner s, int quote) {
    final len = s.length;
    s.emitLength(TokenKind.string, 1);
    while (!s.atEnd) {
      final at = s.scanUntil2(quote, chBackslash);
      s.emit(TokenKind.string, at);
      if (s.atEnd) {
        return;
      }
      if (s.current == quote) {
        s.emitLength(TokenKind.string, 1);
        return;
      }
      final next = s.pos + 1;
      s.emit(TokenKind.escape, next < len ? s.characterEnd(next) : len);
    }
  }

  static LexStateNode? _stringBody(TokenScanner s, LexStateNode frame) {
    final mdString = (frame.flags & 1) != 0;
    final len = s.length;
    while (!s.atEnd) {
      final at = mdString
          ? s.scanUntil2(chBacktick, chBackslash)
          : s.scanUntil2(chDoubleQuote, chBackslash);
      s.emit(TokenKind.string, at);
      if (s.atEnd) {
        return frame;
      }
      if (s.current == chBackslash) {
        final next = s.pos + 1;
        s.emit(TokenKind.escape, next < len ? s.characterEnd(next) : len);
      } else if (mdString) {
        if (s.peek(1) == chDoubleQuote) {
          s.emitLength(TokenKind.string, 2);
          return frame.parent;
        }
        s.emitLength(TokenKind.string, 1);
      } else {
        s.emitLength(TokenKind.string, 1);
        return frame.parent;
      }
    }
    return frame;
  }

  /// Scans an identifier including hyphenated Mermaid names such as
  /// `stateDiagram-v2` and `xychart-beta` without swallowing arrow operators.
  static int _scanKeywordOrIdent(TokenScanner s, int start) {
    final len = s.length;
    var i = s.scanIdentifier(start);
    while (i + 1 < len &&
        s.unitAt(i) == chMinus &&
        isIdentStartUnit(s.unitAt(i + 1))) {
      // Stop before sequence arrow `-x` / `->>` / `->` / `-)`.
      final next = s.unitAt(i + 1);
      if (next == 0x78 &&
          (i + 2 >= len ||
              !isIdentPartUnit(s.unitAt(i + 2)) ||
              _isCrossArrow(s, start, i))) {
        break;
      }
      i = s.scanIdentifier(i + 1);
    }
    return i;
  }

  /// Whether the `-x` at [at] is the arrow of a message without spaces, as in
  /// `Alice-xBob: text`, whose first name begins at [start].
  ///
  /// A small letter after it makes a hyphenated word, such as `pre-xmas: 5`.
  static bool _isCrossArrow(TokenScanner s, int start, int at) {
    final next = s.unitAt(at + 2);
    if (next >= 0x61 && next <= 0x7A || s.skipBlanks(0) != start) {
      return false;
    }
    final colon = s.skipBlanks(_scanMermaidWord(s, at + 2));
    return s.unitAt(colon) == chColon && !s.startsWithAt(':::', colon);
  }

  static int _scanMermaidWord(TokenScanner s, int start) {
    final len = s.length;
    var i = start;
    while (i < len) {
      final c = s.unitAt(i);
      if (c < 128 && _mermaidIdent[c] == 0) {
        break;
      }
      i++;
    }
    return i;
  }

  static bool _followedByArrow(TokenScanner s, int end) {
    final next = s.skipBlanks(end);
    if (next >= s.length) {
      return false;
    }
    return _sequenceOrClassArrowAt(s, next) > 0;
  }

  static bool _startsFlowConnector(TokenScanner s, int start) =>
      s.startsWithAt('o--o', start) || s.startsWithAt('x--x', start);

  static int _sequenceOrClassArrow(TokenScanner s) =>
      _sequenceOrClassArrowAt(s, s.pos);

  static int _sequenceOrClassArrowAt(TokenScanner s, int at) {
    const arrows = [
      '<<-->>',
      '<<->>',
      '<-.->',
      '<-->',
      '<==>',
      '-->>',
      '-.->',
      '..|>',
      '--|>',
      '<|--',
      'o--o',
      'x--x',
      '-->',
      '---',
      '--x',
      '--)',
      '--o',
      '->>',
      '==>',
      '===',
      '-.-',
      '~~~',
      '..*',
      '..o',
      '--*',
      '<--',
      '<..',
      '->',
      '-x',
      '-)',
      '*--',
      'o--',
    ];
    for (final arrow in arrows) {
      if (s.startsWithAt(arrow, at)) {
        var len = arrow.length;
        final after = s.unitAt(at + len);
        if ((after == chPlus || after == chMinus) &&
            (arrow.endsWith('>') ||
                arrow.endsWith(')') ||
                arrow.endsWith('x'))) {
          len++;
        }
        return len;
      }
    }
    return 0;
  }

  static int _erArrow(TokenScanner s) => _erArrowAt(s, s.pos);

  static int _erArrowAt(TokenScanner s, int at) {
    const lefts = ['||', '|o', 'o|', '}|', '|{', '}o', 'o{'];
    for (final left in lefts) {
      if (s.startsWithAt(left, at)) {
        final mid = at + 2;
        if (s.startsWithAt('--', mid) || s.startsWithAt('..', mid)) {
          final rightAt = mid + 2;
          for (final right in lefts) {
            if (s.startsWithAt(right, rightAt)) {
              return 6;
            }
          }
        }
      }
    }
    return 0;
  }

  /// Emits a Mermaid node shape such as `[label]`, `(["label"])`, `[(DB)]`,
  /// leaving `"` strings to the normal string scanner when present.
  static void _nodeShape(TokenScanner s) {
    final start = s.pos;
    var openLen = 1;
    final p1 = s.peek(1);
    if (p1 == chOpenBracket ||
        p1 == chOpenParen ||
        p1 == chSlash ||
        p1 == chBackslash) {
      openLen = 2;
    }
    s.emitLength(TokenKind.punctuation, openLen);
    if (s.current == chDoubleQuote) {
      return;
    }
    final len = s.length;
    var close = -1;
    var closeLen = 1;
    for (var i = s.pos; i < len; i++) {
      final c = s.unitAt(i);
      if (c == chDoubleQuote) {
        _emitLabelRange(s, i);
        return;
      }
      if (openLen == 2) {
        final closes = switch (p1) {
          chOpenBracket => c == chCloseBracket,
          chOpenParen => c == chCloseParen,
          // Leaning sides that differ make a trapezoid: `[/text\]`.
          _ => c == chSlash || c == chBackslash,
        };
        if (closes && s.unitAt(i + 1) == chCloseBracket) {
          close = i;
          closeLen = 2;
          break;
        }
      } else if (c == chCloseBracket) {
        close = i;
        closeLen = 1;
        break;
      }
      if (c == chPercent && s.unitAt(i + 1) == chPercent) {
        _emitLabelRange(s, i);
        return;
      }
    }
    if (close < 0) {
      // Unclosed shape on this line: emit only up to EOL/comment.
      if (s.pos > start) {
        _emitLabelRange(s, len);
      }
      return;
    }
    _emitLabelRange(s, close);
    s.emitLength(TokenKind.punctuation, closeLen);
  }

  /// Emits prose message text from [from] up to `%%` or EOL without breaking
  /// on apostrophes or keywords, highlighting inline HTML tags and `#entity;`
  /// escapes.
  static void _emitProseTail(TokenScanner s, int from) {
    final len = s.length;
    var stop = len;
    for (var i = from; i + 1 < len; i++) {
      if (s.unitAt(i) == chPercent && s.unitAt(i + 1) == chPercent) {
        stop = i;
        break;
      }
    }
    s.emit(TokenKind.plain, s.skipBlanks(from));
    if (s.pos < stop) {
      _emitLabelRange(s, stop);
    }
  }

  static void _emitLabelRange(TokenScanner s, int limit) {
    while (s.pos < limit) {
      final c = s.current;
      if (c == chLess) {
        final tagEnd = _inlineTagEnd(s, s.pos, limit);
        if (tagEnd > s.pos) {
          s.emit(TokenKind.tag, tagEnd);
          continue;
        }
        s.emitLength(TokenKind.string, 1);
      } else if (c == chHash) {
        final semi = s.indexOfChar(chSemicolon, s.pos + 1);
        if (semi > s.pos + 1 && semi < limit && semi - s.pos <= 10) {
          s.emit(TokenKind.escape, semi + 1);
          continue;
        }
        s.emitLength(TokenKind.string, 1);
      } else {
        final next = s.scanUntil2(chLess, chHash);
        final end = next < limit ? next : limit;
        if (end <= s.pos) {
          s.emit(TokenKind.string, s.characterEnd(s.pos));
        } else {
          s.emit(TokenKind.string, end);
        }
      }
    }
  }

  static int _inlineTagEnd(TokenScanner s, int start, int limit) {
    final next = s.unitAt(start + 1);
    if (!isAlphaUnit(next) && next != chSlash) {
      return -1;
    }
    final max = start + 24 < limit ? start + 24 : limit;
    for (var i = start + 1; i < max; i++) {
      final c = s.unitAt(i);
      if (c == chGreater) {
        return i + 1;
      }
      if (!isIdentPartUnit(c) && c != chSlash && c != chSpace) {
        return -1;
      }
    }
    return -1;
  }
}
