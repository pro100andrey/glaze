/// PlantUML diagram language definition and lexer.
library;

import '../kernel/ascii.dart';
import '../kernel/char_table.dart';
import '../kernel/editing.dart';
import '../kernel/language.dart';
import '../kernel/scanner.dart';
import '../kernel/state_table.dart';
import '../kernel/token.dart';
import '../kernel/word_table.dart';

/// PlantUML (`.puml`, `.plantuml`, `.pu`, `.iuml`, `.wsd`): `@startuml`/
/// `@enduml` directives, `!include`/`!define` macros, `'` line comments and
/// `/' ... '/` block comments, sequence/class/state/activity keywords, arrows
/// with prose labels, `<<stereotype>>` annotations, and `#Color` constants.
const plantumlLanguage = Language(
  name: 'plantuml',
  aliases: ['puml', 'uml'],
  extensions: ['puml', 'plantuml', 'pu', 'iuml', 'wsd'],
  editing: EditingData(
    lineComment: "'",
    blockComment: (open: "/'", close: "'/"),
    quotes: '"',
  ),
  lexer: _PlantUmlLexer(),
);

const _comment = 1;
const _string = 2;
const _note = 3;

const _kwBit = 1;
const _proseKwBit = 2;
const _actorKwBit = 4;

final _words = WordTable.combine([
  (
    const [
      'participant',
      'actor',
      'boundary',
      'control',
      'entity',
      'database',
      'collections',
      'queue',
      'as',
      'activate',
      'deactivate',
      'destroy',
    ],
    _actorKwBit,
  ),
  (
    const [
      'autonumber',
      'header',
      'footer',
      'legend',
      'end',
      'note',
      'rnote',
      'hnote',
      'endnote',
      'endrnote',
      'endhnote',
      'left',
      'right',
      'top',
      'bottom',
      'over',
      'of',
      'create',
      'box',
      'skinparam',
      'style',
      'class',
      'interface',
      'abstract',
      'enum',
      'annotation',
      'package',
      'namespace',
      'rectangle',
      'component',
      'node',
      'cloud',
      'frame',
      'folder',
      'artifact',
      'storage',
      'state',
      'if',
      'then',
      'elseif',
      'endif',
      'while',
      'endwhile',
      'fork',
      'again',
      'start',
      'stop',
      'detach',
      'kill',
      'hide',
      'show',
      'scale',
      'extends',
      'implements',
    ],
    _kwBit,
  ),
  (
    const [
      'title',
      'group',
      'alt',
      'else',
      'opt',
      'loop',
      'par',
      'break',
      'critical',
      'return',
    ],
    _proseKwBit,
  ),
]);

final class _PlantUmlLexer extends Lexer {
  const _PlantUmlLexer();

  @override
  StateId skipLine(TokenScanner s, StateId state) {
    if (state.isRoot && !s.isBalancedGuest) {
      final first = s.skipBlanks(0);
      final ch = first < s.length ? s.unitAt(first) | 0x20 : 0;
      // `note`, `rnote`, `hnote`, `floating note`.
      if (ch != 0x6E &&
          ch != 0x66 &&
          ch != 0x72 &&
          ch != 0x68 &&
          s.scanUntil2(chSlash, chDoubleQuote) >= s.length) {
        return StateId.root;
      }
    }
    return lexLine(s, state);
  }

  @override
  StateId lexLine(TokenScanner s, StateId state) {
    var frame = s.states[state];
    var expectActor = false;
    var firstToken = true;
    var sawNoteStart = false;
    var sawColon = false;
    while (!s.atEnd) {
      if (frame != null) {
        if (frame.mode == _comment) {
          frame = _commentBody(s, frame);
        } else if (frame.mode == _string) {
          frame = _stringBody(s, frame);
        } else {
          frame = _noteBody(s, frame);
        }
        continue;
      }
      final c = s.current;
      if (isBlankUnit(c)) {
        s.emit(TokenKind.plain, s.skipBlanks());
      } else if (c == chSlash && s.peek(1) == chQuote) {
        s.emitLength(TokenKind.comment, 2);
        frame = _commentBody(s, s.states.node(_comment));
        firstToken = false;
      } else if (c == chQuote && _atLineStart(s)) {
        s.emitRest(TokenKind.comment);
        firstToken = false;
      } else if (c == chAt && isAlphaUnit(s.peek(1))) {
        final end = s.scanIdentifier(s.pos + 1);
        s.emit(TokenKind.macro, end);
        firstToken = false;
      } else if (c == chBang && isAlphaUnit(s.peek(1)) && _atLineStart(s)) {
        s.emitRest(TokenKind.macro);
        firstToken = false;
      } else if (c == chDoubleQuote) {
        s.emitLength(TokenKind.string, 1);
        frame = _stringBody(s, s.states.node(_string));
        firstToken = false;
      } else if (c == chHash) {
        final end = s.scanIdentifier(s.pos + 1);
        s.emit(
          end > s.pos + 1 ? TokenKind.constant : TokenKind.punctuation,
          end > s.pos + 1 ? end : s.pos + 1,
        );
        firstToken = false;
      } else if (c == chColon) {
        s.emitLength(TokenKind.punctuation, 1);
        frame = _emitProseTail(s, null);
        expectActor = false;
        sawColon = true;
        firstToken = false;
      } else if (c == chLess && s.peek(1) == chLess) {
        final close = s.indexFrom('>>', s.pos + 2);
        s.emit(
          close >= 0 ? TokenKind.annotation : TokenKind.operator,
          close >= 0 ? close + 2 : s.pos + 2,
        );
        firstToken = false;
      } else if (c == chMinus ||
          c == chDot ||
          c == chLess ||
          c == chStar ||
          c == chOpenBrace) {
        final arrow = _arrowLength(s, s.pos);
        if (arrow > 0) {
          s.emitLength(TokenKind.operator, arrow);
          expectActor = true;
        } else if (c == chOpenBrace) {
          s.emitLength(TokenKind.punctuation, 1);
        } else {
          s.emitLength(TokenKind.operator, 1);
        }
        firstToken = false;
      } else if (c == chCloseBrace ||
          c == chOpenParen ||
          c == chCloseParen ||
          c == chOpenBracket ||
          c == chCloseBracket ||
          c == chComma) {
        s.emitLength(TokenKind.punctuation, 1);
        firstToken = false;
      } else if (isDigitUnit(c)) {
        s.emit(TokenKind.number, s.numberEnd());
        firstToken = false;
      } else if (isIdentStartUnit(c)) {
        final start = s.pos;
        final end = s.scanWord();
        final tag = s.lookupLastWord(_words, start, end);
        if (firstToken && _isNoteKeyword(s, start, end)) {
          // `note "text" as N` is whole; a quote further on is a name.
          final after = s.skipBlanks(end);
          sawNoteStart = after >= s.length || s.unitAt(after) != chDoubleQuote;
        }
        if (firstToken && _isFloating(s, start, end)) {
          s.emit(TokenKind.keyword, end);
          continue;
        }
        firstToken = false;
        if (s.unitAt(start) == 0x6F &&
            end == start + 1 &&
            s.startsWithAt('o--', start)) {
          s.emitLength(TokenKind.operator, 3);
          expectActor = true;
        } else if ((tag & _proseKwBit) != 0) {
          s.emit(TokenKind.keyword, end);
          expectActor = false;
          final after = s.skipBlanks(end);
          if (after < s.length &&
              !(s.unitAt(after) == chSlash && s.unitAt(after + 1) == chQuote)) {
            frame = _emitProseTail(s, null);
          }
        } else if ((tag & _actorKwBit) != 0) {
          s.emit(TokenKind.keyword, end);
          expectActor = true;
        } else if ((tag & _kwBit) != 0) {
          s.emit(TokenKind.keyword, end);
          expectActor = false;
        } else if (expectActor || _followedByArrow(s, end)) {
          s.emit(TokenKind.type, end);
          expectActor = false;
        } else {
          s.emit(TokenKind.plain, end);
          expectActor = false;
        }
      } else {
        // `/ note` stands beside the note before it.
        firstToken = firstToken && c == chSlash;
        s.emit(TokenKind.plain, s.characterEnd(s.pos));
      }
    }
    if (frame == null && sawNoteStart && !sawColon) {
      frame = s.states.node(_note);
    }
    return s.states.idOf(frame);
  }

  static bool _isNoteKeyword(TokenScanner s, int start, int end) {
    final len = end - start;
    if (len == 4) {
      return s.startsWithAt('note', start);
    }
    if (len == 5) {
      return s.startsWithAt('rnote', start) || s.startsWithAt('hnote', start);
    }
    return false;
  }

  /// Whether the word is the `floating` of `floating note left`.
  static bool _isFloating(TokenScanner s, int start, int end) {
    if (!s.isWord(start, end, 'floating')) {
      return false;
    }
    final next = s.skipBlanks(end);
    return _isNoteKeyword(s, next, s.scanIdentifier(next));
  }

  static bool _isNoteCloseKeyword(TokenScanner s, int start, int end) {
    final len = end - start;
    if (len == 7) {
      return s.startsWithAt('endnote', start);
    }
    if (len == 8) {
      return s.startsWithAt('endrnote', start) ||
          s.startsWithAt('endhnote', start);
    }
    return false;
  }

  static LexStateNode? _noteBody(TokenScanner s, LexStateNode frame) {
    final first = s.skipBlanks(0);
    if (s.pos == 0 && first < s.length) {
      if (s.unitAt(first) == chQuote) {
        s
          ..emit(TokenKind.plain, first)
          ..emitRest(TokenKind.comment);
        return frame;
      }
      if (isIdentStartUnit(s.unitAt(first))) {
        final end = s.scanIdentifier(first);
        if (_isNoteCloseKeyword(s, first, end)) {
          final after = s.skipBlanks(end);
          if (after == s.length ||
              (s.unitAt(after) == chSlash && s.unitAt(after + 1) == chQuote)) {
            s
              ..emit(TokenKind.plain, first)
              ..emit(TokenKind.keyword, end);
            return null;
          }
        } else if (end - first == 3 && s.startsWithAt('end', first)) {
          final secondStart = s.skipBlanks(end);
          if (secondStart > end &&
              secondStart < s.length &&
              isIdentStartUnit(s.unitAt(secondStart))) {
            final secondEnd = s.scanIdentifier(secondStart);
            if (_isNoteKeyword(s, secondStart, secondEnd)) {
              final after = s.skipBlanks(secondEnd);
              if (after == s.length ||
                  (s.unitAt(after) == chSlash &&
                      s.unitAt(after + 1) == chQuote)) {
                s
                  ..emit(TokenKind.plain, first)
                  ..emit(TokenKind.keyword, end)
                  ..emit(TokenKind.plain, secondStart)
                  ..emit(TokenKind.keyword, secondEnd);
                return null;
              }
            }
          }
        }
      }
    }
    return _emitProseTail(s, frame);
  }

  static bool _atLineStart(TokenScanner s) {
    for (var i = 0; i < s.pos; i++) {
      if (!isBlankUnit(s.unitAt(i))) {
        return false;
      }
    }
    return true;
  }

  static bool _followedByArrow(TokenScanner s, int end) {
    final next = s.skipBlanks(end);
    return next < s.length && _arrowLength(s, next) > 0;
  }

  static int _arrowLength(TokenScanner s, int at) {
    const arrows = [
      '<-->',
      '<|..',
      '<|--',
      '..|>',
      '--|>',
      '->>',
      '<<-',
      '-->',
      '..>',
      '<--',
      '<..',
      '---',
      '...',
      '*--',
      'o--',
      '--*',
      '--o',
      '->',
      '<-',
      '..',
      '--',
    ];
    for (final arrow in arrows) {
      if (s.startsWithAt(arrow, at)) {
        return arrow.length;
      }
    }
    // Styled arrow `-[#red]->` or `-[#blue,dashed]->`.
    if (s.startsWithAt('-[#', at)) {
      final close = s.indexOfChar(chCloseBracket, at + 3);
      if (close > at + 3 && s.startsWithAt(']->', close)) {
        return close + 3 - at;
      }
      if (close > at + 3 && s.startsWithAt(']-->', close)) {
        return close + 4 - at;
      }
    }
    return 0;
  }

  static LexStateNode? _commentBody(TokenScanner s, LexStateNode frame) {
    final close = s.indexOf("'/");
    if (close < 0) {
      s.emitRest(TokenKind.comment);
      return frame;
    }
    s.emit(TokenKind.comment, close + 2);
    return frame.parent;
  }

  static LexStateNode? _stringBody(TokenScanner s, LexStateNode frame) {
    final len = s.length;
    while (!s.atEnd) {
      final at = s.scanUntil2(chDoubleQuote, chBackslash);
      s.emit(TokenKind.string, at);
      if (s.atEnd) {
        return frame;
      }
      if (s.current == chDoubleQuote) {
        s.emitLength(TokenKind.string, 1);
        return frame.parent;
      }
      final next = s.pos + 1;
      s.emit(TokenKind.escape, next < len ? s.characterEnd(next) : len);
    }
    return frame;
  }

  /// Emits message or note prose up to EOL or an embedded `/' ... '/` block
  /// comment, preserving [outer] (`_note` or `null`).
  static LexStateNode? _emitProseTail(TokenScanner s, LexStateNode? outer) {
    s.emit(TokenKind.plain, s.skipBlanks());
    while (!s.atEnd) {
      final at = s.indexFrom("/'", s.pos);
      if (at < 0) {
        s.emitRest(TokenKind.string);
        return outer;
      }
      s
        ..emit(TokenKind.string, at)
        ..emitLength(TokenKind.comment, 2);
      final open = _commentBody(s, s.states.node(_comment, parent: outer));
      if (!identical(open, outer)) {
        return open;
      }
    }
    return outer;
  }
}
