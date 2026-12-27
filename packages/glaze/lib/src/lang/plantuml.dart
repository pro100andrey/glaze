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
const _block = 3; // text up to `end note`; flags: index in _blockNames
const _activity = 4; // `:text` up to `;`
const _bracket = 5; // `component c [` up to `]`

const _kwBit = 1;
const _proseKwBit = 2; // the rest of the line is text
const _actorKwBit = 4;
const _leadKwBit = 8; // a keyword only as the first word of a line
const _condBit = 16; // text in parentheses follows

/// How far brackets are looked ahead for their end, so that a long line of
/// open ones stays linear.
const _maxLook = 1000;

const _blockNames = ['note', 'legend', 'title', 'header', 'footer', 'ref'];
const _noteBlock = 0;
const _legendBlock = 1;
const _refBlock = 5;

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
      'legend',
      'header',
      'footer',
      'caption',
      'mainframe',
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
  (
    const [
      'newpage',
      'ref',
      'usecase',
      'object',
      'map',
      'json',
      'yaml',
      'remove',
      'restore',
      'repeat',
      'repeatwhile',
      'backward',
      'switch',
      'case',
      'endswitch',
      'split',
      'partition',
      'card',
      'file',
      'person',
      'agent',
      'hexagon',
      'stack',
      'process',
      'action',
      'label',
      'circle',
      'diamond',
      'protocol',
      'struct',
      'exception',
      'metaclass',
      'stereotype',
      'dataclass',
      'record',
      'sprite',
      'together',
      'port',
      'portin',
      'portout',
      'endlegend',
      'endtitle',
      'endheader',
      'endfooter',
      'endref',
    ],
    _leadKwBit,
  ),
  (
    const [
      'if',
      'elseif',
      'else',
      'while',
      'endwhile',
      'repeat',
      'repeatwhile',
      'backward',
      'switch',
      'case',
    ],
    _condBit,
  ),
]);

/// Commands also read with capitals at the start of a line. Words that name
/// types of fields, as in `State state`, are not among them.
final _anyCase = WordSet(const [
  'participant',
  'activate',
  'deactivate',
  'autonumber',
  'skinparam',
  'hide',
  'show',
  'end',
  'endif',
  'endnote',
  'if',
  'elseif',
  'while',
  'endwhile',
  'start',
  'stop',
], caseless: true);

final class _PlantUmlLexer extends Lexer {
  const _PlantUmlLexer();

  @override
  StateId skipLine(TokenScanner s, StateId state) {
    if (state.isRoot && !s.isBalancedGuest) {
      final first = s.skipBlanks(0);
      final ch = first < s.length ? s.unitAt(first) : -1;
      final opens = switch (ch | 0x20) {
        // note, floating note, rnote, ref, right header, hnote, header,
        // repeat :text, legend, left header, title, backward:text
        0x6E || 0x66 || 0x72 || 0x68 || 0x6C || 0x74 || 0x62 => ch >= 0,
        0x63 => s.startsWithAt('center', first),
        _ => ch == chColon || ch == chHash || ch == chAmp,
      };
      if (!opens &&
          s.indexOfChar(chOpenBracket) < 0 &&
          s.scanUntil2(chSlash, chDoubleQuote) >= s.length) {
        return StateId.root;
      }
    }
    return lexLine(s, state);
  }

  @override
  StateId lexLine(TokenScanner s, StateId state) {
    var frame = s.states[state];
    var expectActor = false; // a name follows
    var afterArrow = false; // and it is one even if it reads as a keyword
    var afterKeyword = false; // `(a b)` and `[a b]` are names
    var firstToken = true;
    var keywordLine = false;
    var condition = false;
    var block = -1;
    var sawColon = false;
    var quoteEnd = -1; // end of a quoted text that begins the line
    if (frame != null && frame.mode != _comment && _endsDiagram(s)) {
      frame = null;
    }
    while (!s.atEnd) {
      if (frame != null) {
        frame = switch (frame.mode) {
          _comment => _commentBody(s, frame),
          _string => _stringBody(s, frame),
          _activity => _activityBody(s, frame),
          _bracket => _bracketBody(s, frame),
          _ => _blockBody(s, frame),
        };
        firstToken = false;
        continue;
      }
      final c = s.current;
      if (isBlankUnit(c)) {
        s.emit(TokenKind.plain, s.skipBlanks());
        continue;
      }
      if (firstToken && _separator(s, c)) {
        firstToken = false;
        continue;
      }
      final isFirst = firstToken;
      firstToken = false;
      if (c == chSlash && s.peek(1) == chQuote) {
        s.emitLength(TokenKind.comment, 2);
        frame = _commentBody(s, s.states.node(_comment));
        continue;
      }
      if (c == chQuote && isFirst) {
        s.emitRest(TokenKind.comment);
        continue;
      }
      if (!isFirst) {
        final marks = _activationLength(s);
        if (marks > 0) {
          s.emitLength(TokenKind.operator, marks);
          expectActor = false;
          continue;
        }
      }
      // A name `x` or `o` may begin the line; further on it ends an arrow.
      final arrow =
          isFirst && c != chMinus && c != chLess && c != chDot && c != chEquals
          ? 0
          : _arrowLength(s, s.pos);
      // `- field` is private.
      if (arrow > (isFirst ? 1 : 0)) {
        s.emitLength(TokenKind.operator, arrow);
        final close = isFirst ? _activityEnd(s) : -1;
        if (close > s.pos) {
          // `-> text;`
          s
            ..emit(TokenKind.plain, s.skipBlanks())
            ..emit(TokenKind.string, close)
            ..emitLength(TokenKind.punctuation, 1);
        } else {
          expectActor = true;
          afterArrow = true;
        }
        continue;
      }
      if (c == chAt && isAlphaUnit(s.peek(1))) {
        s.emit(TokenKind.macro, s.scanIdentifier(s.pos + 1));
      } else if (c == chBang &&
          isFirst &&
          (isAlphaUnit(s.peek(1)) || s.peek(1) == chDollar)) {
        s.emitRest(TokenKind.macro);
      } else if (c == chDoubleQuote) {
        s.emitLength(TokenKind.string, 1);
        final open = _stringBody(s, s.states.node(_string));
        // `usecase U as "..."` and `--> "..."` may go on for lines.
        frame = expectActor ? open : null;
        // `--> "1" Class`
        expectActor = expectActor && afterArrow;
        if (isFirst) {
          quoteEnd = s.pos;
        }
      } else if (c == chHash) {
        final end = _colorEnd(s);
        if (isFirst && s.unitAt(end) != chColon) {
          // `#field` is protected.
          s.emitLength(TokenKind.operator, 1);
        } else if (end > s.pos + 1) {
          s.emit(TokenKind.constant, end);
          firstToken = isFirst;
        } else {
          s.emitLength(TokenKind.punctuation, 1);
        }
      } else if (c == chColon) {
        if (s.peek(1) == chColon) {
          // `A::counter`
          s.emitLength(TokenKind.punctuation, 2);
          continue;
        }
        final next = s.peek(1);
        if ((isFirst || expectActor) && next >= 0 && !isBlankUnit(next)) {
          final close = isFirst ? _activityEnd(s) : -1;
          final name = close > 0 ? -1 : _colonNameEnd(s);
          if (name > 0) {
            // The actor `:Main Admin:`
            s
              ..emitLength(TokenKind.punctuation, 1)
              ..emit(TokenKind.type, name)
              ..emitLength(TokenKind.punctuation, 1);
            expectActor = false;
            continue;
          }
          if (isFirst) {
            s.emitLength(TokenKind.punctuation, 1);
            frame = _activityBody(s, s.states.node(_activity));
            continue;
          }
        }
        final isData = s.pos == quoteEnd && _beginsData(s, s.pos + 1);
        s.emitLength(TokenKind.punctuation, 1);
        if (!isData) {
          frame = _emitProseTail(s, null);
        }
        expectActor = false;
        sawColon = true;
      } else if (c == chLess && s.peek(1) == chLess) {
        final close = _stereotypeEnd(s);
        s.emit(
          close >= 0 ? TokenKind.annotation : TokenKind.operator,
          close >= 0 ? close : s.pos + 2,
        );
      } else if (c == chLess &&
          isFirst &&
          (s.startsWith('<style>') || s.startsWith('</style>'))) {
        s.emit(TokenKind.tag, s.indexOfChar(chGreater) + 1);
      } else if (c == chOpenParen || c == chOpenBracket) {
        final close = _closing(s, c);
        final TokenKind? inner;
        if (close <= s.pos + 1) {
          inner = null;
        } else if (c == chOpenParen &&
            (condition || isFirst && _isElseif(s, close + 1))) {
          condition = true;
          inner = TokenKind.string;
        } else if ((isFirst || expectActor || afterKeyword) &&
            _isNameInside(s, close)) {
          inner = TokenKind.type;
        } else {
          inner = null;
        }
        final isLabel =
            c == chOpenBracket &&
            expectActor &&
            inner != null &&
            !isBlankUnit(s.unitAt(s.pos - 1)) &&
            _beginsTarget(s, s.skipBlanks(close + 1));
        final opensText = c == chOpenBracket && keywordLine && close < 0;
        s.emitLength(TokenKind.punctuation, 1);
        if (inner != null) {
          s
            ..emit(isLabel ? TokenKind.string : inner, close)
            ..emitLength(TokenKind.punctuation, 1);
          expectActor = isLabel;
        } else if (opensText) {
          s
            ..emit(TokenKind.plain, s.skipBlanks())
            ..emitRest(TokenKind.string);
          frame = s.states.node(_bracket);
        }
      } else if (c == chCloseBrace ||
          c == chOpenBrace ||
          c == chCloseParen ||
          c == chCloseBracket ||
          c == chComma) {
        s.emitLength(TokenKind.punctuation, 1);
      } else if (c == chMinus ||
          c == chDot ||
          c == chLess ||
          c == chStar ||
          isFirst && (c == chPlus || c == chTilde)) {
        s.emit(
          TokenKind.operator,
          c == chStar ? s.scanRunOf(chStar) : s.pos + 1,
        );
      } else if (isDigitUnit(c)) {
        s.emit(TokenKind.number, s.numberEnd());
      } else if (isIdentStartUnit(c)) {
        final start = s.pos;
        final end = s.scanWord();
        var tag = s.lookupLastWord(_words, start, end);
        if (isFirst) {
          if (s.isWord(start, end, 'floating') &&
              _noteLength(s, s.skipBlanks(end)) > 0) {
            s.emit(TokenKind.keyword, end);
            firstToken = true;
            continue;
          }
          final side = s.skipBlanks(end);
          if ((s.isWord(start, end, 'left') ||
                  s.isWord(start, end, 'right') ||
                  s.isWord(start, end, 'center')) &&
              (s.startsWithAt('header', side) ||
                  s.startsWithAt('footer', side))) {
            s.emit(TokenKind.keyword, end);
            firstToken = true;
            continue;
          }
          block = _blockAt(s, start, end);
          if (block == _noteBlock || s.hasWord(_anyCase, start, end)) {
            tag |= _kwBit;
          }
          condition = (tag & _condBit) != 0;
        } else {
          tag &= ~(_proseKwBit | _leadKwBit);
          if (condition && _isBetweenConditions(s, start, end)) {
            tag |= _kwBit;
          }
        }
        final isName =
            afterArrow &&
                expectActor &&
                !s.isWord(start, end, 'as') &&
                !_isOldIf(s, start, end) ||
            isFirst && tag != 0 && block < 0 && _followedByArrow(s, end);
        afterKeyword = !isName && tag != 0;
        keywordLine = keywordLine || isFirst && afterKeyword;
        final after = s.skipBlanks(end);
        if (!isName &&
            (tag & _proseKwBit) != 0 &&
            s.unitAt(after) != chColon &&
            !(condition && s.unitAt(after) == chOpenParen)) {
          s.emit(TokenKind.keyword, end);
          expectActor = false;
          if (block >= 0) {
            continue;
          }
          if (after + 1 == s.length && s.unitAt(after) == chOpenBrace) {
            continue;
          }
          if (after < s.length &&
              !(s.unitAt(after) == chSlash && s.unitAt(after + 1) == chQuote)) {
            frame = _emitProseTail(s, null);
          }
        } else if (!isName && (tag & _actorKwBit) != 0) {
          s.emit(TokenKind.keyword, end);
          expectActor = true;
          afterArrow = false;
        } else if (!isName && tag != 0) {
          s.emit(TokenKind.keyword, end);
          expectActor = false;
          // `repeat :text;` and `backward:text;`
          firstToken =
              isFirst &&
              s.unitAt(after) == chColon &&
              (s.isWord(start, end, 'repeat') ||
                  s.isWord(start, end, 'backward'));
        } else if (expectActor || _followedByArrow(s, end, quoted: true)) {
          s.emit(TokenKind.type, end);
          expectActor = false;
        } else {
          s.emit(TokenKind.plain, end);
          expectActor = false;
        }
      } else {
        // `/ note` and `& note` stand beside the line before them.
        firstToken = isFirst && (c == chSlash || c == chAmp);
        s.emit(TokenKind.plain, s.characterEnd(s.pos));
      }
    }
    if (frame == null && block >= 0 && !sawColon) {
      frame = s.states.node(_block, flags: block);
    }
    return s.states.idOf(frame);
  }

  /// End of the `<<stereotype>>` that begins here, or -1.
  static int _stereotypeEnd(TokenScanner s) {
    for (var i = s.pos + 2; i < s.length && i < s.pos + _maxLook; i++) {
      if (s.unitAt(i) == chGreater && s.unitAt(i + 1) == chGreater) {
        return i + 2;
      }
    }
    return -1;
  }

  static int _trimmedEnd(TokenScanner s) {
    var end = s.length;
    while (end > 0 && isBlankUnit(s.unitAt(end - 1))) {
      end--;
    }
    return end;
  }

  /// Whether the line is `@enduml` or the like, which ends any open text.
  static bool _endsDiagram(TokenScanner s) {
    if (s.pos != 0) {
      return false;
    }
    final first = s.skipBlanks(0);
    return s.startsWithAt('@end', first) && isAlphaUnit(s.unitAt(first + 4));
  }

  /// Length of `note`, `rnote`, or `hnote` at [at] in any case, or 0.
  static int _noteLength(TokenScanner s, int at) {
    final c = s.unitAt(at) | 0x20;
    final from = c == 0x72 || c == 0x68 ? at + 1 : at;
    return s.hasLowerAt('note', from) && s.scanIdentifier(from) == from + 4
        ? from + 4 - at
        : 0;
  }

  /// Which block of text the word at [start] opens on the lines below, as an
  /// index in [_blockNames], or -1.
  static int _blockAt(TokenScanner s, int start, int end) {
    final last = _trimmedEnd(s);
    if (s.unitAt(last - 1) == chOpenBrace) {
      return -1;
    }
    var after = s.skipBlanks(end);
    if (_noteLength(s, start) == end - start) {
      // `note "text" as N` is whole; a quote further on is a name.
      if (s.unitAt(after) == chDoubleQuote) {
        return -1;
      }
      final first = s.unitAt(start);
      if (first == 0x6E || first == 0x72 || first == 0x68) {
        return s.unitAt(after) == chColon ? -1 : _noteBlock;
      }
      // `Note note` is a field.
      for (final word in const ['left', 'right', 'top', 'bottom', 'over']) {
        if (s.hasLowerAt(word, after)) {
          return _noteBlock;
        }
      }
      return -1;
    }
    if (s.isWord(start, end, 'ref')) {
      return s.startsWithAt('over ', after) ? _refBlock : -1;
    }
    for (var i = _legendBlock; i < _refBlock; i++) {
      if (!s.isWord(start, end, _blockNames[i])) {
        continue;
      }
      while (i == _legendBlock && after < last) {
        final wordEnd = s.scanIdentifier(after);
        if (!s.isWord(after, wordEnd, 'left') &&
            !s.isWord(after, wordEnd, 'right') &&
            !s.isWord(after, wordEnd, 'center') &&
            !s.isWord(after, wordEnd, 'top') &&
            !s.isWord(after, wordEnd, 'bottom')) {
          break;
        }
        after = s.skipBlanks(wordEnd);
      }
      return after >= last ? i : -1;
    }
    return -1;
  }

  static LexStateNode? _blockBody(TokenScanner s, LexStateNode frame) {
    final first = s.skipBlanks(0);
    if (s.pos == 0 && first < s.length) {
      if (s.unitAt(first) == chQuote) {
        s
          ..emit(TokenKind.plain, first)
          ..emitRest(TokenKind.comment);
        return frame;
      }
      final block = frame.flags;
      if (s.unitAt(first) == chCloseBrace &&
          block > _legendBlock &&
          block < _refBlock) {
        // `title` was a member of a class.
        s.emit(TokenKind.plain, first);
        return null;
      }
      if (s.hasLowerAt('end', first)) {
        final name = s.skipBlanks(first + 3);
        final length = block == _noteBlock
            ? _noteLength(s, name)
            : s.hasLowerAt(_blockNames[block], name)
            ? _blockNames[block].length
            : 0;
        final after = s.skipBlanks(name + length);
        if (length > 0 &&
            (after == s.length ||
                (s.unitAt(after) == chSlash &&
                    s.unitAt(after + 1) == chQuote))) {
          s
            ..emit(TokenKind.plain, first)
            ..emit(TokenKind.keyword, first + 3)
            ..emit(
              name > first + 3 ? TokenKind.plain : TokenKind.keyword,
              name,
            )
            ..emit(TokenKind.keyword, name + length);
          return null;
        }
      }
    }
    return _emitProseTail(s, frame);
  }

  /// Offset of the `;` that ends the text of an activity on this line, or -1.
  static int _activityEnd(TokenScanner s) {
    for (var i = s.length - 1; i > s.pos; i--) {
      if (s.unitAt(i) == chSemicolon) {
        final after = s.skipBlanks(i + 1);
        if (after >= s.length ||
            s.startsWithAt('<<', after) ||
            s.startsWithAt("/'", after)) {
          return i;
        }
      }
    }
    return -1;
  }

  static LexStateNode? _activityBody(TokenScanner s, LexStateNode frame) {
    final isHead = s.pos > 0;
    s.emit(TokenKind.plain, s.skipBlanks());
    if (!isHead && s.current == chQuote) {
      s.emitRest(TokenKind.comment);
      return frame;
    }
    final end = s.current == chSemicolon ? s.pos : _activityEnd(s);
    if (end >= 0) {
      s
        ..emit(TokenKind.string, end)
        ..emitLength(TokenKind.punctuation, 1);
      return null;
    }
    final textAt = s.pos;
    final last = s.unitAt(_trimmedEnd(s) - 1);
    s.emitRest(TokenKind.string);
    // The connector `:(A)` and the shapes `:text|`, `:text>`, `:text]`.
    return isHead &&
            (last == chCloseParen && s.unitAt(textAt) == chOpenParen ||
                last == chBar ||
                last == chLess ||
                last == chGreater ||
                last == chSlash ||
                last == chCloseBracket ||
                last == chCloseBrace)
        ? null
        : frame;
  }

  static LexStateNode? _bracketBody(TokenScanner s, LexStateNode frame) {
    s.emit(TokenKind.plain, s.skipBlanks());
    final end = _trimmedEnd(s);
    final int close;
    if (s.current == chCloseBracket) {
      close = s.pos;
    } else if (s.unitAt(end - 1) == chCloseBracket &&
        s.unitAt(end - 2) != chCloseBracket) {
      close = end - 1;
    } else {
      s.emitRest(TokenKind.string);
      return frame;
    }
    s
      ..emit(TokenKind.string, close)
      ..emitLength(TokenKind.punctuation, 1);
    return null;
  }

  /// End of the name in `:Main Admin:` at the current colon, or -1.
  static int _colonNameEnd(TokenScanner s) {
    final close = s.indexOfChar(chColon, s.pos + 1);
    if (close <= s.pos + 1 || isBlankUnit(s.unitAt(close - 1))) {
      return -1;
    }
    final after = s.unitAt(close + 1);
    return after < 0 || isBlankUnit(after) || after == chSlash ? close : -1;
  }

  /// Whether a value of JSON stands at [at] or after blanks.
  static bool _beginsData(TokenScanner s, int at) {
    final first = s.skipBlanks(at);
    final c = s.unitAt(first);
    return c == chDoubleQuote ||
        c == chOpenBracket ||
        c == chOpenBrace ||
        c == chMinus ||
        isDigitUnit(c) ||
        s.startsWithAt('true', first) ||
        s.startsWithAt('false', first) ||
        s.startsWithAt('null', first);
  }

  /// Whether [at] begins the activity behind the label of `-->[label] "A"`.
  static bool _beginsTarget(TokenScanner s, int at) {
    final c = s.unitAt(at);
    return c == chDoubleQuote ||
        c == chOpenParen ||
        c == chEquals ||
        isIdentStartUnit(c) && !s.startsWithAt('as ', at);
  }

  /// Whether the word is the `if` of `--> if "Some Test" then`.
  static bool _isOldIf(TokenScanner s, int start, int end) =>
      s.isWord(start, end, 'if') &&
      s.unitAt(s.skipBlanks(end)) == chDoubleQuote;

  static bool _isElseif(TokenScanner s, int at) =>
      s.startsWithAt('elseif', s.skipBlanks(at));

  static bool _isBetweenConditions(TokenScanner s, int start, int end) =>
      s.isWord(start, end, 'is') ||
      s.isWord(start, end, 'equals') ||
      s.isWord(start, end, 'not');

  /// Offset of the bracket that closes the current [open], -1 if there is
  /// none on the line, or the current offset if it is too far away.
  static int _closing(TokenScanner s, int open) {
    final close = open == chOpenParen ? chCloseParen : chCloseBracket;
    var depth = 0;
    for (var i = s.pos; i < s.length; i++) {
      if (i > s.pos + _maxLook) {
        return s.pos;
      }
      final c = s.unitAt(i);
      if (c == open) {
        depth++;
      } else if (c == close && --depth == 0) {
        return i;
      }
    }
    return -1;
  }

  /// Whether the brackets that open here and close at [close] hold a name, as
  /// in `(Use the application)` and `[First Component]`, and not `[*]`,
  /// `(A, B)`, `(10)`, or `[-> A`.
  static bool _isNameInside(TokenScanner s, int close) {
    final from = s.pos + 1;
    final first = s.unitAt(from);
    if (first == chStar ||
        first == chOpenBracket ||
        first == chHash ||
        first == chEquals ||
        first == 0x48 && (close == from + 1 || s.unitAt(from + 1) == chStar) ||
        _arrowLength(s, from) > 0) {
      return false;
    }
    var isNumber = true;
    for (var i = from; i < close; i++) {
      final c = s.unitAt(i);
      if (c == chComma) {
        return false;
      }
      isNumber = isNumber && isDigitUnit(c);
    }
    return !isNumber;
  }

  /// End of the color at the current `#`: `#red`, `#red-green`, or
  /// `#line:red;line.bold;text:red`.
  static int _colorEnd(TokenScanner s) {
    final from = s.pos + 1;
    var end = s.scanIdentifier(from);
    if (end == from) {
      return end;
    }
    var next = s.unitAt(end);
    if ((next == chMinus ||
            // `|#red|Lane|`
            next == chBar && s.unitAt(s.skipBlanks(0)) != chBar ||
            next == chSlash ||
            next == chBackslash) &&
        s.scanIdentifier(end + 1) > end + 1) {
      end = s.scanIdentifier(end + 1);
      next = s.unitAt(end);
    } else if (next == chColon || next == chDot) {
      if (!s.isWord(from, end, 'line') &&
          !s.isWord(from, end, 'text') &&
          !s.isWord(from, end, 'back') &&
          !s.isWord(from, end, 'header')) {
        return end;
      }
    }
    if (next != chSemicolon && next != chColon && next != chDot) {
      return end;
    }
    while (end < s.length &&
        !isBlankUnit(s.unitAt(end)) &&
        s.unitAt(end) != chOpenBrace &&
        s.unitAt(end) != chCloseBracket) {
      end++;
    }
    return end;
  }

  /// Emits a line of `--`, `..`, `==`, or `__` with its text, as in
  /// `== Start ==` and `...5 minutes later...`.
  static bool _separator(TokenScanner s, int c) {
    if (c != chMinus && c != chDot && c != chEquals && c != chUnderscore ||
        s.peek(1) != c) {
      return false;
    }
    final end = _trimmedEnd(s);
    final run = s.scanRunOf(c);
    if (run >= end) {
      s.emit(TokenKind.operator, end);
      return true;
    }
    if (s.unitAt(run) == chGreater ||
        s.unitAt(end - 1) != c ||
        s.unitAt(end - 2) != c) {
      return false;
    }
    var close = end;
    while (close > run && s.unitAt(close - 1) == c) {
      close--;
    }
    s
      ..emit(TokenKind.operator, run)
      ..emit(TokenKind.plain, s.skipBlanks())
      ..emit(TokenKind.string, close)
      ..emit(TokenKind.operator, end);
    return true;
  }

  /// Length of `++`, `--`, `**`, `!!`, or a pair of them behind the receiver
  /// of a message, or 0.
  static int _activationLength(TokenScanner s) {
    var end = s.pos;
    while (end < s.pos + 4) {
      final c = s.unitAt(end);
      if (c != chPlus && c != chMinus && c != chStar && c != chBang ||
          s.unitAt(end + 1) != c) {
        break;
      }
      end += 2;
    }
    if (end == s.pos) {
      return 0;
    }
    final after = s.skipBlanks(end);
    final next = s.unitAt(after);
    return after >= s.length ||
            next == chColon ||
            next == chHash && isIdentStartUnit(s.unitAt(after + 1)) ||
            next == chHash && isDigitUnit(s.unitAt(after + 1))
        ? end - s.pos
        : 0;
  }

  /// Whether an arrow follows [end], with [quoted] also behind the
  /// cardinality in `Class "1" *-- Other`.
  static bool _followedByArrow(TokenScanner s, int end, {bool quoted = false}) {
    var next = s.skipBlanks(end);
    if (quoted && s.unitAt(next) == chDoubleQuote) {
      final close = s.indexOfChar(chDoubleQuote, next + 1);
      if (close < 0) {
        return false;
      }
      next = s.skipBlanks(close + 1);
    }
    return next < s.length && _arrowLength(s, next) > 0;
  }

  /// Length of the arrow at [at], or 0.
  ///
  /// It is a line of `-`, `.`, `=`, or `~` with an optional head at either
  /// end, and a style or a direction inside: `-->`, `<|--`, `-[#red]->`,
  /// `-left->`, `}|..|{`, `o\\--`.
  static int _arrowLength(TokenScanner s, int at) {
    final bodyAt = at + _leftHeadLength(s, at);
    final c = s.unitAt(bodyAt);
    if (c != chMinus && c != chDot && c != chEquals && c != chTilde) {
      return 0;
    }
    final firstEnd = s.scanRunOf(c, bodyAt);
    var end = firstEnd;
    var inside = _styleEnd(s, firstEnd);
    if (c == chMinus || c == chDot) {
      inside = _styleEnd(s, inside + _directionLength(s, inside));
      final circle = inside + _circleLength(s, inside);
      if (s.unitAt(circle) == c) {
        inside = circle;
      }
    }
    if (inside > firstEnd) {
      if (s.unitAt(inside) == c) {
        end = s.scanRunOf(c, inside);
      } else if (s.unitAt(inside - 1) == chCloseBracket &&
          _rightHeadLength(s, inside) > 0) {
        end = inside;
      }
    }
    final line = end - bodyAt;
    final right = _rightHeadLength(s, end);
    final hasPoint = right > 0 && _hasPoint(s, end, right);
    final isBlankBefore = at == 0 || isBlankUnit(s.unitAt(at - 1));
    final behind = s.unitAt(end + right);
    if (line == 1) {
      if (c == chEquals || c == chTilde) {
        return c == chEquals && hasPoint ? end + right - at : 0;
      }
      final left = s.unitAt(bodyAt - 1);
      final hasLine =
          bodyAt > at && (left == chLess || left == chStar || left == chBar) ||
          isBlankBefore &&
              at > 0 &&
              (right > 0 || behind < 0 || isBlankUnit(behind));
      if (!hasPoint && !hasLine) {
        return 0;
      }
    } else if (end > firstEnd && right == 0 && bodyAt == at) {
      // `a -left- b`, but not `a-left-b`.
      if (!isBlankBefore || behind >= 0 && !isBlankUnit(behind)) {
        return 0;
      }
    }
    return end + right - at;
  }

  static bool _hasPoint(TokenScanner s, int at, int length) {
    for (var i = at; i < at + length; i++) {
      if (s.unitAt(i) == chGreater) {
        return true;
      }
    }
    return false;
  }

  static int _styleEnd(TokenScanner s, int at) {
    if (s.unitAt(at) != chOpenBracket) {
      return at;
    }
    for (var i = at + 1; i < s.length && i < at + _maxLook; i++) {
      if (s.unitAt(i) == chCloseBracket) {
        return i > at + 1 ? i + 1 : at;
      }
    }
    return at;
  }

  /// Length of the `0`, `0)`, `(0`, or `(0)` inside `-(0)-`, or 0.
  static int _circleLength(TokenScanner s, int at) {
    final digit = s.unitAt(at) == chOpenParen ? at + 1 : at;
    if (s.unitAt(digit) != chZero) {
      return 0;
    }
    return digit + (s.unitAt(digit + 1) == chCloseParen ? 2 : 1) - at;
  }

  static int _directionLength(TokenScanner s, int at) {
    final end = s.scanIdentifier(at);
    if (end == at || end > at + 5) {
      return 0;
    }
    const words = [
      'left', 'le', 'l', 'right', 'ri', 'r', //
      'up', 'u', 'down', 'do', 'd',
    ];
    for (final word in words) {
      if (s.isWord(at, end, word)) {
        return end - at;
      }
    }
    return 0;
  }

  static int _leftHeadLength(TokenScanner s, int at) {
    final next = s.unitAt(at + 1);
    switch (s.unitAt(at)) {
      case chLess:
        if (next == chLess) {
          return s.unitAt(at + 2) == chBar ? 3 : 2;
        }
        return next == chBar ? (s.unitAt(at + 2) == chBar ? 3 : 2) : 1;
      case chBar:
        return next == chBar || next == 0x6F ? 2 : 0;
      case chCloseBrace:
        return next == chBar || next == 0x6F ? 2 : 1;
      case chStar || chPlus || chCaret || chHash:
        return 1;
      case chOpenParen:
        return next == chCloseParen ? 2 : 0;
      case chZero || chCloseParen || chAt when at > 0:
        // `a 0)-- b`
        return isBlankUnit(s.unitAt(at - 1))
            ? next == chCloseParen
                  ? 2
                  : 1
            : 0;
      case 0x6F || 0x78:
        return next == chLess || next == chSlash || next == chBackslash
            ? 1 + _leftHeadLength(s, at + 1)
            : 1;
      case final c && (chSlash || chBackslash):
        return next == c ? 2 : 1;
    }
    return 0;
  }

  static int _rightHeadLength(TokenScanner s, int at) {
    final next = s.unitAt(at + 1);
    var end = at;
    switch (s.unitAt(at)) {
      case chGreater:
        end += next == chGreater ? 2 : 1;
      case final c && (chSlash || chBackslash):
        end += next == c ? 2 : 1;
      case chBar:
        if (next == chBar) {
          return s.unitAt(at + 2) == chGreater ? 3 : 2;
        }
        return next == chGreater || next == chOpenBrace || next == 0x6F ? 2 : 0;
      case 0x6F when next == chOpenBrace || next == chBar:
        return 2;
      case 0x6F || 0x78 || chHash:
        return _isWordPart(next) ? 0 : 1;
      case chPlus:
        return next == chPlus || _isWordPart(next) ? 0 : 1;
      case chStar || chCaret || chOpenBrace:
        return 1;
      case chColon:
        // `--:|>`
        return next == chBar && s.unitAt(at + 2) == chGreater ? 3 : 0;
      case chOpenParen || chZero || chAt:
        // `--(`, `--(0`, `--0)`, and `--()`
        final length = _circleLength(s, at);
        final close = length > 0
            ? at + length
            : at + (next == chCloseParen ? 2 : 1);
        final behind = s.unitAt(close);
        return behind < 0 || isBlankUnit(behind) ? close - at : 0;
      default:
        return 0;
    }
    // `->x`, `->>o`, and `-\\o`
    final mark = s.unitAt(end);
    return (mark == 0x6F || mark == 0x78) && !_isWordPart(s.unitAt(end + 1))
        ? end + 1 - at
        : end - at;
  }

  static bool _isWordPart(int unit) =>
      isIdentStartUnit(unit) || isDigitUnit(unit);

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
