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
    if (state.isRoot &&
        !s.isBalancedGuest &&
        s.scanUntil2(chSlash, chDoubleQuote) >= s.length) {
      return StateId.root;
    }
    return lexLine(s, state);
  }

  @override
  StateId lexLine(TokenScanner s, StateId state) {
    var frame = s.states[state];
    var expectActor = false;
    while (!s.atEnd) {
      if (frame != null) {
        frame = frame.mode == _comment
            ? _commentBody(s, frame)
            : _stringBody(s, frame);
        continue;
      }
      final c = s.current;
      if (isBlankUnit(c)) {
        s.emit(TokenKind.plain, s.skipBlanks());
      } else if (c == chSlash && s.peek(1) == chQuote) {
        s.emitLength(TokenKind.comment, 2);
        frame = _commentBody(s, s.states.node(_comment));
      } else if (c == chQuote) {
        s.emitRest(TokenKind.comment);
      } else if (c == chAt && isAlphaUnit(s.peek(1))) {
        final end = s.scanIdentifier(s.pos + 1);
        s.emit(TokenKind.macro, end);
      } else if (c == chBang && isAlphaUnit(s.peek(1)) && _atLineStart(s)) {
        s.emitRest(TokenKind.macro);
      } else if (c == chDoubleQuote) {
        s.emitLength(TokenKind.string, 1);
        frame = _stringBody(s, s.states.node(_string));
      } else if (c == chHash) {
        final end = s.scanIdentifier(s.pos + 1);
        s.emit(
          end > s.pos + 1 ? TokenKind.constant : TokenKind.punctuation,
          end > s.pos + 1 ? end : s.pos + 1,
        );
      } else if (c == chColon) {
        s.emitLength(TokenKind.punctuation, 1);
        frame = _emitProseTail(s);
        expectActor = false;
      } else if (c == chLess && s.peek(1) == chLess) {
        final close = s.indexFrom('>>', s.pos + 2);
        s.emit(
          close >= 0 ? TokenKind.annotation : TokenKind.operator,
          close >= 0 ? close + 2 : s.pos + 2,
        );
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
      } else if (c == chCloseBrace ||
          c == chOpenParen ||
          c == chCloseParen ||
          c == chOpenBracket ||
          c == chCloseBracket ||
          c == chComma) {
        s.emitLength(TokenKind.punctuation, 1);
      } else if (isDigitUnit(c)) {
        s.emit(TokenKind.number, s.numberEnd());
      } else if (isIdentStartUnit(c)) {
        final start = s.pos;
        final end = s.scanWord();
        final tag = s.lookupLastWord(_words, start, end);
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
              s.unitAt(after) != chQuote &&
              !(s.unitAt(after) == chSlash && s.unitAt(after + 1) == chQuote)) {
            frame = _emitProseTail(s);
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
        s.emit(TokenKind.plain, s.characterEnd(s.pos));
      }
    }
    return s.states.idOf(frame);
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
    return null;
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
        return null;
      }
      final next = s.pos + 1;
      s.emit(TokenKind.escape, next < len ? s.characterEnd(next) : len);
    }
    return frame;
  }

  /// Emits message text up to EOL or an embedded `/' ... '/` block comment.
  static LexStateNode? _emitProseTail(TokenScanner s) {
    s.emit(TokenKind.plain, s.skipBlanks());
    while (!s.atEnd) {
      final at = s.indexFrom("/'", s.pos);
      if (at < 0) {
        s.emitRest(TokenKind.string);
        return null;
      }
      s
        ..emit(TokenKind.string, at)
        ..emitLength(TokenKind.comment, 2);
      final open = _commentBody(s, s.states.node(_comment));
      if (open != null) {
        return open;
      }
    }
    return null;
  }
}
