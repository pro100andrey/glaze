/// Mermaid diagram language definition and lexer.
library;

import 'dart:math' as math;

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
const _note = 4; // lines up to `end note`
const _descr = 5; // `accDescr { ... }`

const _diagramBit = 1;

/// How far the end of a label is looked for, so that a long line of open ones
/// stays linear.
const _maxLook = 1000;

const _kwBit = 2;
const _proseKwBit = 4;
const _actorKwBit = 8;
const _constBit = 16;
const _fnBit = 32;
const _leadKwBit = 64; // a keyword only where a statement begins with it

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
  (
    const [
      'namespace',
      'requirement',
      'functionalRequirement',
      'interfaceRequirement',
      'performanceRequirement',
      'physicalRequirement',
      'designConstraint',
      'element',
      'service',
      'group',
      'junction',
    ],
    _leadKwBit,
  ),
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
      // `note left of A` and `accDescr {` may go on below.
      final first = s.unitAt(s.skipBlanks(0));
      if (first != 0x6E && first != 0x61) {
        return StateId.root;
      }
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
    var parenDepth = 0;
    final lineStart = s.skipBlanks(0);
    var statement = lineStart;
    // Where a word that can be the name of a node has just ended.
    var nameEnd = -1;
    var opensNote = false;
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
          case _note:
            frame = _noteBody(s, frame);
            continue;
          case _descr:
            frame = _descrBody(s, frame);
            continue;
        }
      }
      final c = s.current;
      if (s.pos == nameEnd && _nodeLabel(s)) {
        continue;
      }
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
        } else if (braceDepth > 0 ||
            parenDepth > 0 ||
            _isGitCommand(s, statement) ||
            _isPortBeforeArrow(s, s.pos + 1)) {
          s.emitLength(TokenKind.punctuation, 1);
        } else {
          final after = s.skipBlanks(s.pos + 1);
          s.emitLength(TokenKind.punctuation, 1);
          if (s.unitAt(after) == chOpenBrace) {
            // `links Alice: { ... }`
            s
              ..emit(TokenKind.plain, after)
              ..emitLength(TokenKind.punctuation, 1);
            braceDepth++;
          } else if (after < s.length) {
            _emitProseTail(s, s.pos);
          }
        }
        opensNote = false;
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
      } else if (c == chLess || c == chSlash || c == chBackslash) {
        final arrow = _arrowLength(s, s.pos);
        if (arrow > 0) {
          s.emitLength(TokenKind.operator, arrow);
          expectActor = true;
        } else if (c != chLess || s.peek(1) != chLess) {
          s.emitLength(TokenKind.plain, 1);
        } else {
          final close = _indexWithin(s, '>>', s.pos + 2);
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
        final arrow = _arrowLength(s, s.pos);
        if (_edgeText(s)) {
          expectActor = true;
        } else if (arrow > 0) {
          s.emitLength(TokenKind.operator, arrow);
          expectActor = true;
        } else if (c == chMinus && isDigitUnit(s.peek(1))) {
          s
            ..emitLength(TokenKind.number, 1)
            ..emit(TokenKind.number, s.numberEnd());
        } else if (c == chDot && isDigitUnit(s.peek(1))) {
          s.emit(TokenKind.number, s.numberEnd());
        } else {
          s.emit(
            TokenKind.operator,
            c == chDot ? s.scanRunOf(chDot) : s.pos + 1,
          );
        }
      } else if (isDigitUnit(c)) {
        s.emit(TokenKind.number, s.numberEnd());
      } else if (isIdentStartUnit(c)) {
        final start = s.pos;
        final end = _scanKeywordOrIdent(s, start);
        final tag = s.lookupRange(_words, start, end);
        final erLen = _erArrowAt(s, start);
        // `o--` and `x--x`: the letter is an end of the link.
        final linkLen = end == start + 1 ? _arrowLength(s, start) : 0;
        if (erLen > 0 || linkLen > 0) {
          s.emitLength(TokenKind.operator, erLen > 0 ? erLen : linkLen);
          expectActor = true;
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
        } else if ((tag & _proseKwBit) != 0 &&
            (start == statement || _isPieTitle(s, statement, start, end)) &&
            !_followedByArrow(s, end)) {
          s.emit(TokenKind.keyword, end);
          expectActor = false;
          final after = s.skipBlanks(end);
          if (start == lineStart &&
              s.unitAt(after) == chOpenBrace &&
              s.isWord(start, end, 'accDescr')) {
            s
              ..emit(TokenKind.plain, after)
              ..emitLength(TokenKind.punctuation, 1);
            frame = s.states.node(_descr);
          } else if (after < s.length &&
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
        } else if ((tag & _kwBit) != 0 ||
            (tag & _leadKwBit) != 0 &&
                start == statement &&
                _beginsName(s, s.skipBlanks(end))) {
          if (start == lineStart && _opensNote(s, start, end)) {
            opensNote = true;
          }
          s.emit(TokenKind.keyword, end);
          expectActor = false;
        } else if ((tag & _constBit) != 0) {
          s.emit(TokenKind.constant, end);
          expectActor = false;
        } else if ((tag & _fnBit) != 0 &&
            s.unitAt(s.skipBlanks(end)) == chOpenParen) {
          s.emit(TokenKind.function, end);
          expectActor = false;
        } else if (expectActor || _followedByArrow(s, end)) {
          s.emit(TokenKind.type, end);
          nameEnd = end;
          expectActor = false;
        } else {
          // `+deposit(amount)` is a method, not a node with a label.
          if (start != statement + 1 || isBlankUnit(s.unitAt(start - 1))) {
            nameEnd = end;
          }
          final after = s.skipBlanks(end);
          if (after < s.length && s.unitAt(after) == chColon) {
            s.emit(TokenKind.key, end);
          } else {
            s.emit(TokenKind.plain, end);
          }
          expectActor = false;
        }
      } else if (c == chOpenParen) {
        // `Alice()->>John`, `foo ()-- bar`
        final arrow = _arrowLength(s, s.pos);
        if (arrow > 0) {
          s.emitLength(TokenKind.operator, arrow);
          expectActor = true;
        } else {
          s.emitLength(TokenKind.punctuation, 1);
          parenDepth++;
        }
      } else if (c == chCloseParen) {
        s.emitLength(TokenKind.punctuation, 1);
        if (parenDepth > 0) {
          parenDepth--;
        }
      } else if (c == chSemicolon) {
        s.emitLength(TokenKind.punctuation, 1);
        statement = s.skipBlanks();
      } else if (c == chCloseBracket || c == chComma) {
        s.emitLength(TokenKind.punctuation, 1);
      } else {
        s.emit(TokenKind.plain, s.characterEnd(s.pos));
      }
    }
    if (frame == null && opensNote) {
      frame = s.states.node(_note);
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
    return next < s.length &&
        (_arrowLength(s, next) > 0 ||
            _erArrowAt(s, next) > 0 ||
            s.startsWithAt('-.', next));
  }

  /// Length of the link or message arrow at [at], or 0.
  ///
  /// It is a line of `-`, `=`, `.`, `~`, or `-.-` with an optional head at
  /// either end, as in `-->`, `<|--`, `o--o`, `-.->`, `()->>`, and `/|-`.
  static int _arrowLength(TokenScanner s, int at) {
    final bodyAt = at + _leftHeadLength(s, at);
    final hasLeft = bodyAt > at;
    final c = s.unitAt(bodyAt);
    if (c != chMinus && c != chEquals && c != chDot && c != chTilde) {
      return 0;
    }
    var bodyEnd = s.scanRunOf(c, bodyAt);
    var line = bodyEnd - bodyAt;
    if (c == chMinus && line == 1 && s.unitAt(bodyEnd) == chDot) {
      bodyEnd = s.scanRunOf(chDot, bodyEnd);
      if (s.unitAt(bodyEnd) != chMinus) {
        return 0;
      }
      bodyEnd++;
      line = 3;
    }
    final leftUnit = s.unitAt(at);
    final leftLetter = hasLeft && (leftUnit == 0x6F || leftUnit == 0x78);
    if (leftLetter && line < 2) {
      return 0;
    }
    final right = _rightHeadLength(s, bodyEnd);
    if (leftLetter && s.unitAt(bodyEnd) == chGreater) {
      // A node called `o` or `x`: `x-->y`.
      return 0;
    }
    if (right == 0) {
      final least = switch (c) {
        chTilde => 3,
        chMinus => hasLeft && leftUnit != chLess ? 1 : 2,
        _ => 2,
      };
      // Dots alone are an ellipsis.
      if (line < least || c == chDot && line > 2 && !hasLeft) {
        return 0;
      }
    } else if (c == chTilde || c != chMinus && line < 2) {
      return 0;
    }
    var end = bodyEnd + right;
    // `->>+` activates and `-->>-` deactivates.
    final after = s.unitAt(end);
    final head = right > 0 ? s.unitAt(end - 1) : -1;
    if ((after == chPlus || after == chMinus) &&
        (head == chGreater || head == 0x78 || head == chCloseParen)) {
      end++;
    }
    return end - at;
  }

  static int _leftHeadLength(TokenScanner s, int at) {
    final next = s.unitAt(at + 1);
    switch (s.unitAt(at)) {
      case chLess:
        return next == chLess || next == chBar ? 2 : 1;
      case chStar || 0x6F || 0x78:
        return 1;
      case chOpenParen:
        // `()->>` and `()<<->>`
        return next == chCloseParen
            ? s.unitAt(at + 2) == chLess
                  ? 2 + _leftHeadLength(s, at + 2)
                  : 2
            : 0;
      case final c && (chSlash || chBackslash):
        return next == chBar || next == c ? 2 : 0;
    }
    return 0;
  }

  static int _rightHeadLength(TokenScanner s, int at) {
    final next = s.unitAt(at + 1);
    final length = switch (s.unitAt(at)) {
      chGreater => next == chGreater ? 2 : 1,
      chBar when next == chGreater || next == chSlash || next == chBackslash =>
        2,
      final c && (chSlash || chBackslash) when next == c => 2,
      chCloseParen || chStar || 0x6F || 0x78 => 1,
      _ => 0,
    };
    // `->>()John`
    return s.unitAt(at + length) == chOpenParen &&
            s.unitAt(at + length + 1) == chCloseParen
        ? length + 2
        : length;
  }

  /// Emits a link with its text, `-- text -->`, and says whether there is one.
  static bool _edgeText(TokenScanner s) {
    final start = s.pos;
    final c = s.current;
    final dotted = c == chMinus && s.peek(1) == chDot;
    if (!dotted && (c != chMinus && c != chEquals || s.peek(1) != c)) {
      return false;
    }
    final textAt = s.skipBlanks(start + 2);
    if (s.unitAt(start + 2) == c ||
        s.unitAt(textAt) == chDoubleQuote ||
        _rightHeadLength(s, start + 2) > 0 && textAt == start + 2 ||
        dotted && s.unitAt(start + 2) == chMinus) {
      return false;
    }
    final last = math.min(s.length - 1, textAt + _maxLook);
    for (var i = textAt + 1; i < last; i++) {
      final unit = s.unitAt(i);
      if (unit == chPercent && s.unitAt(i + 1) == chPercent ||
          unit == chColon) {
        return false;
      }
      final int length;
      if (dotted) {
        final dots = unit == chDot ? s.scanRunOf(chDot, i) : i;
        length = dots > i && s.unitAt(dots) == chMinus
            ? dots + 1 + _rightHeadLength(s, dots + 1) - i
            : 0;
      } else {
        length = unit == c ? _arrowLength(s, i) : 0;
        if (length == 2) {
          return false;
        }
      }
      if (length > 0) {
        s
          ..emit(TokenKind.operator, start + 2)
          ..emit(TokenKind.plain, textAt);
        _emitLabelRange(s, i);
        s.emitLength(TokenKind.operator, length);
        return true;
      }
    }
    return false;
  }

  /// Emits the shape and the text of a node behind its name, `(text)`,
  /// `{text}`, or `>text]`, and says whether there is one.
  ///
  /// A text in quotes is left to the string scanner.
  static bool _nodeLabel(TokenScanner s) {
    final start = s.pos;
    final int openLength;
    final String close;
    switch (s.current) {
      case chOpenParen:
        (openLength, close) = switch (s.peek(1)) {
          chOpenParen => s.peek(2) == chOpenParen ? (3, ')))') : (2, '))'),
          chOpenBracket => (2, '])'),
          chMinus => (2, '-)'),
          _ => (1, ')'),
        };
      case chOpenBrace:
        (openLength, close) = s.peek(1) == chOpenBrace ? (2, '}}') : (1, '}');
      case chGreater:
        (openLength, close) = (1, ']');
      default:
        return false;
    }
    final textAt = start + openLength;
    final end = _indexWithin(s, close, textAt);
    if (end <= textAt) {
      return false;
    }
    for (var i = textAt; i < end; i++) {
      if (s.unitAt(i) == chDoubleQuote) {
        return false;
      }
    }
    final behind = end + close.length;
    final after = s.skipBlanks(behind);
    final unit = s.unitAt(after);
    if (after < s.length &&
        unit != chSemicolon &&
        unit != chAmp &&
        unit != chAt &&
        !(unit == chPercent && s.unitAt(after + 1) == chPercent) &&
        !s.startsWithAt(':::', after) &&
        !s.startsWithAt('-.', after) &&
        _arrowLength(s, after) == 0) {
      return false;
    }
    s.emitLength(TokenKind.punctuation, openLength);
    _emitLabelRange(s, end);
    s.emit(TokenKind.punctuation, behind);
    return true;
  }

  /// Like `s.indexFrom`, but looks no further than [_maxLook].
  static int _indexWithin(TokenScanner s, String text, int from) {
    final last = math.min(s.length, from + _maxLook);
    for (var i = from; i < last; i++) {
      if (s.startsWithAt(text, i)) {
        return i;
      }
    }
    return -1;
  }

  static bool _isPieTitle(TokenScanner s, int statement, int start, int end) =>
      s.startsWithAt('pie', statement) && s.isWord(start, end, 'title');

  /// Whether the statement is one of a `gitGraph`, where `id: "a" tag: "b"`
  /// are attributes.
  static bool _isGitCommand(TokenScanner s, int statement) =>
      s.startsWithAt('commit ', statement) ||
      s.startsWithAt('merge ', statement) ||
      s.startsWithAt('cherry-pick ', statement);

  /// Whether a side of an `architecture` edge stands at [at]: `db:L -- R:api`.
  static bool _isPortBeforeArrow(TokenScanner s, int at) {
    final side = s.unitAt(at);
    return (side == 0x4C || side == 0x52 || side == 0x54 || side == 0x42) &&
        isBlankUnit(s.unitAt(at + 1)) &&
        _arrowLength(s, s.skipBlanks(at + 1)) > 0;
  }

  static bool _beginsName(TokenScanner s, int at) =>
      isIdentStartUnit(s.unitAt(at)) || s.unitAt(at) == chDoubleQuote;

  /// Whether the word begins `note left of A` or `note right of A`, whose text
  /// is on the lines below unless a colon follows.
  static bool _opensNote(TokenScanner s, int start, int end) {
    if (!s.isWord(start, end, 'note')) {
      return false;
    }
    final side = s.skipBlanks(end);
    return s.startsWithAt('left of ', side) ||
        s.startsWithAt('right of ', side);
  }

  static LexStateNode? _noteBody(TokenScanner s, LexStateNode frame) {
    final first = s.skipBlanks(0);
    if (s.pos == 0 && s.startsWithAt('end', first)) {
      final word = s.skipBlanks(first + 3);
      if (word > first + 3 &&
          s.startsWithAt('note', word) &&
          s.skipBlanks(word + 4) == s.length) {
        s
          ..emit(TokenKind.plain, first)
          ..emit(TokenKind.keyword, first + 3)
          ..emit(TokenKind.plain, word)
          ..emit(TokenKind.keyword, word + 4);
        return null;
      }
    }
    s.emit(TokenKind.plain, s.skipBlanks());
    _emitLabelRange(s, s.length);
    return frame;
  }

  static LexStateNode? _descrBody(TokenScanner s, LexStateNode frame) {
    s.emit(TokenKind.plain, s.skipBlanks());
    final close = s.indexOfChar(chCloseBrace);
    if (close < 0) {
      s.emitRest(TokenKind.string);
      return frame;
    }
    s
      ..emit(TokenKind.string, close)
      ..emitLength(TokenKind.punctuation, 1);
    return null;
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
