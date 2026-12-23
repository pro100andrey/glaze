/// PHP language definition and lexer (embedded in HTML with suspended frame
/// resumption).
library;

import '../kernel/ascii.dart';
import '../kernel/char_table.dart';
import '../kernel/editing.dart';
import '../kernel/language.dart';
import '../kernel/scanner.dart';
import '../kernel/state_table.dart';
import '../kernel/token.dart';
import '../kernel/word_table.dart';
import 'html.dart';

/// PHP inside HTML: embeds [htmlLanguage] outside `<?php ... ?>` / `<?= ... ?>`
/// / `<?` and resumes suspended HTML state seamlessly across PHP blocks;
/// supports caseless keywords/types, doc comments, attributes, heredocs,
/// nowdocs, and balanced `{$...}` / `${...}` interpolation.
const phpLanguage = Language(
  name: 'php',
  aliases: ['phtml'],
  extensions: ['php', 'phtml'],
  interpreters: ['php'],
  editing: backtickCEditing,
  lexer: _PhpLexer(),
);

const _html = 1;
const _code = 2;
const _comment = 3; // flags: 1 for doc comment
const _string = 4;
const _heredoc = 5;
const _interpolation = 6;
const _quoted = 1;
const _backtick = 2;
const _nowdoc = 1;

const _kwBit = 1;
const _typeBit = 2;
const _constBit = 4;
const _introBit = 8;

final _words = WordTable.combine(
  const [
    (
      [
        '__halt_compiler', 'abstract', 'and', 'as', 'break', 'callable', //
        'case', 'catch', 'class', 'clone', 'const', 'continue', 'declare',
        'default', 'do', 'echo', 'else', 'elseif', 'empty', 'enddeclare',
        'endfor', 'endforeach', 'endif', 'endswitch', 'endwhile', 'enum',
        'eval', 'exit', 'die', 'extends', 'final', 'finally', 'fn', 'for',
        'foreach', 'function', 'global', 'goto', 'if', 'implements', 'include',
        'include_once', 'instanceof', 'insteadof', 'interface', 'isset',
        'list', 'match', 'namespace', 'new', 'or', 'print', 'private',
        'protected', 'public', 'readonly', 'require', 'require_once', 'return',
        'static', 'switch', 'throw', 'trait', 'try', 'unset', 'use', 'var',
        'while', 'xor', 'yield',
      ],
      _kwBit,
    ),
    (
      [
        'int', 'float', 'bool', 'string', 'array', 'object', 'iterable', //
        'mixed', 'void', 'never', 'self', 'parent', 'null',
      ],
      _typeBit,
    ),
    (['true', 'false', 'null'], _constBit),
    (
      [
        'class', 'interface', 'trait', 'enum', 'extends', 'implements', //
        'new', 'instanceof', 'namespace', 'use',
      ],
      _introBit,
    ),
  ],
  caseless: true,
);

/// The state of PHP code outside any `?>`, for Markdown fences that hold PHP
/// without an opening tag. Not part of the public API.
LexStateNode phpCodeFrame(StateTable states) => states.node(_code);

const _braces = BalancedEmbedExit(
  openChar: chOpenBrace,
  closeChar: chCloseBrace,
);

final class _OpenTag extends RawEmbedExit {
  const _OpenTag();

  @override
  int findExit(TokenScanner s, int from, int limit, LexStateNode hostFrame) {
    var i = s.indexFrom('<?', from);
    while (i >= 0 && i < limit) {
      if (_tagLength(s, i) > 0) {
        return i;
      }
      i = s.indexFrom('<?', i + 2);
    }
    return limit;
  }
}

LexStateNode? _below(LexStateNode? frame, TokenScanner s) =>
    identical(frame, s.states.node(_html)) ? null : frame;

int _tagLength(TokenScanner s, int at) {
  if (s.startsWithAt('<?=', at)) {
    return 3;
  }
  if (s.hasLowerAt('php', at + 2)) {
    final after = at + 5 < s.length ? s.unitAt(at + 5) : 0x20;
    return after == 0x20 || after == 0x09 || after == 0x0A || after == 0x0D
        ? 5
        : 0;
  }
  final after = at + 2 < s.length ? s.unitAt(at + 2) : 0x20;
  return after == 0x20 || after == 0x09 ? 2 : 0;
}

final class _PhpLexer extends Lexer {
  const _PhpLexer();

  @override
  StateId skipLine(TokenScanner s, StateId state) {
    if (state.isRoot && !s.isBalancedGuest && s.indexOfChar(0x3C) < 0) {
      return StateId.root;
    }
    return lexLine(s, state);
  }

  @override
  StateId lexLine(TokenScanner s, StateId state) =>
      s.states.idOf(_lex(s, s.states[state]));

  LexStateNode? _lex(TokenScanner s, LexStateNode? start) {
    var frame = start;
    if (s.atEnd) {
      return frame;
    }
    while (!s.atEnd) {
      frame = switch (frame?.mode) {
        null || _html => _text(s, frame),
        _comment => _blockComment(s, frame!),
        _string => _stringBody(s, frame!),
        _heredoc => _heredocBody(s, frame!),
        _interpolation => _interpolate(s, frame!),
        _ => _php(s, frame!),
      };
    }
    return frame;
  }

  LexStateNode? _text(TokenScanner s, LexStateNode? frame) {
    final host = frame ?? s.states.node(_html);
    final next = s.embed(htmlLanguage.lexer, host, const _OpenTag());
    if (next != null) {
      return identical(next, s.states.node(_html)) ? null : next;
    }
    final length = _tagLength(s, s.pos);
    s.emit(TokenKind.macro, s.pos + length);
    return s.states.node(_code, parent: _below(s.suspended, s));
  }

  LexStateNode? _php(TokenScanner s, LexStateNode frame) {
    var typeNext = false;
    while (!s.atEnd) {
      final c = s.current;
      final next = s.peek(1);
      final afterIntroducer = typeNext;
      if (!isBlankUnit(c)) {
        typeNext = false;
      }
      if (isBlankUnit(c)) {
        s.emit(TokenKind.plain, s.skipBlanks());
      } else if (c == chQuestion && next == chGreater) {
        s.emitLength(TokenKind.macro, 2);
        return _below(frame.parent, s);
      } else if (c == chSlash && next == chSlash ||
          c == chHash && next != chOpenBracket) {
        final close = s.indexOf('?>');
        s.emit(TokenKind.comment, close < 0 ? s.length : close);
      } else if (c == chHash) {
        s.emit(TokenKind.annotation, _attributeEnd(s));
      } else if (c == chSlash && next == chStar) {
        final doc = s.peek(2) == chStar && s.peek(3) != chSlash;
        s.emitLength(doc ? TokenKind.docComment : TokenKind.comment, 2);
        return s.states.node(_comment, flags: doc ? 1 : 0, parent: frame);
      } else if (c == chQuote) {
        s.emitLength(TokenKind.string, 1);
        return s.states.node(_string, parent: frame);
      } else if (c == chDoubleQuote || c == _backtickUnit) {
        s.emitLength(TokenKind.string, 1);
        return s.states.node(
          _string,
          flags: _quoted | (c == _backtickUnit ? _backtick : 0),
          parent: frame,
        );
      } else if (c == chLess && next == chLess && s.peek(2) == chLess) {
        final opened = _openHeredoc(s, frame);
        if (opened != null) {
          return opened;
        }
        s.emitLength(TokenKind.operator, 1);
      } else if (c == chDollar) {
        final end = s.scanRunOf(chDollar, s.pos + 1);
        s.emit(TokenKind.variable, s.scanIdentifier(end));
      } else if (isDigitUnit(c) || c == chDot && isDigitUnit(next)) {
        s.emit(TokenKind.number, s.numberEnd());
      } else if (isIdentStartUnit(c) || c == chBackslash) {
        typeNext = _name(s, afterIntroducer);
      } else if (c == chOpenBrace || c == chCloseBrace) {
        if (s.balance()) {
          return null;
        }
        s.emitLength(TokenKind.punctuation, 1);
      } else if ((c < 128 && (asciiFlags[c] & charCOp) != 0) || c == chDot) {
        s.emit(TokenKind.operator, _operatorEnd(s));
      } else if (c == chOpenParen ||
          c == chCloseParen ||
          c == 0x2C ||
          c == chColon ||
          c == 0x3B ||
          c == chOpenBracket ||
          c == chCloseBracket) {
        s.emitLength(TokenKind.punctuation, 1);
      } else {
        s.emitLength(TokenKind.plain, 1);
      }
    }
    return frame;
  }

  bool _name(TokenScanner s, bool declaresType) {
    final start = s.pos;
    final len = s.length;
    var end = start;
    while (end < len) {
      final u = s.unitAt(end);
      if (!isIdentPartUnit(u) && u != chBackslash) {
        break;
      }
      end++;
    }
    if (end == start) {
      s.emitLength(TokenKind.operator, 1);
      return false;
    }
    final after = end < len ? s.unitAt(end) : -1;
    final qualified = _hasBackslash(s, start, end);
    final member =
        s.peek(-1) == chGreater && s.peek(-2) == 0x2D ||
        s.peek(-1) == chColon && s.peek(-2) == chColon;
    final call = after == chOpenParen;
    final tag = qualified ? 0 : s.lookupRange(_words, start, end);
    final TokenKind kind;
    if (member) {
      kind = call
          ? TokenKind.function
          : s.startsWithCapitalAt(start, end)
          ? TokenKind.constant
          : TokenKind.property;
    } else if (qualified) {
      kind = TokenKind.type;
    } else if ((tag & _kwBit) != 0) {
      kind = TokenKind.keyword;
    } else if ((tag & _constBit) != 0) {
      kind = TokenKind.constant;
    } else if ((tag & _typeBit) != 0) {
      kind = TokenKind.type;
    } else if (declaresType) {
      kind = TokenKind.type;
    } else if (call) {
      kind = TokenKind.function;
    } else if (after == chColon && s.peek(end - start + 1) == chColon) {
      kind = TokenKind.type;
    } else if (s.startsWithCapitalAt(start, end)) {
      kind = TokenKind.type;
    } else {
      kind = TokenKind.plain;
    }
    s.emit(kind, end);
    return !member && (tag & _introBit) != 0;
  }

  LexStateNode? _openHeredoc(TokenScanner s, LexStateNode frame) {
    final len = s.length;
    var i = s.skipBlanks(s.pos + 3);
    var quote = 0;
    if (i < len && (s.unitAt(i) == chQuote || s.unitAt(i) == chDoubleQuote)) {
      quote = s.unitAt(i);
      i++;
    }
    final from = i;
    if (i >= len || !isIdentStartUnit(s.unitAt(i))) {
      return null;
    }
    i = s.scanIdentifier(i);
    final label = s.substring(from, i);
    if (quote != 0) {
      if (i >= len || s.unitAt(i) != quote) {
        return null;
      }
      i++;
    }
    s.emit(TokenKind.string, i);
    return s.states.node(
      _heredoc,
      flags: quote == chQuote ? _nowdoc : 0,
      text: label,
      parent: frame,
    );
  }

  LexStateNode? _heredocBody(TokenScanner s, LexStateNode frame) {
    final label = frame.text;
    if (s.pos == 0) {
      final lead = s.skipBlanks(0);
      if (s.startsWithAt(label, lead) &&
          (lead + label.length >= s.length ||
              !isIdentPartUnit(s.unitAt(lead + label.length)))) {
        s.emit(TokenKind.string, lead + label.length);
        return frame.parent;
      }
    }
    if (frame.flags & _nowdoc != 0) {
      s.emitRest(TokenKind.string);
      return frame;
    }
    return _interpolating(s, frame, -1);
  }

  LexStateNode? _blockComment(TokenScanner s, LexStateNode frame) {
    final close = s.indexOf('*/');
    s.emit(
      frame.flags == 1 ? TokenKind.docComment : TokenKind.comment,
      close < 0 ? s.length : close + 2,
    );
    return close < 0 ? frame : frame.parent;
  }

  LexStateNode? _stringBody(TokenScanner s, LexStateNode frame) {
    final quote = frame.flags & _quoted == 0
        ? chQuote
        : frame.flags & _backtick != 0
        ? _backtickUnit
        : chDoubleQuote;
    if (quote == chQuote) {
      while (!s.atEnd) {
        s.emit(TokenKind.string, s.scanUntil2(chQuote, chBackslash));
        if (s.current == chQuote) {
          s.emitLength(TokenKind.string, 1);
          return frame.parent;
        }
        if (s.current == chBackslash) {
          final isEsc = s.peek(1) == chQuote || s.peek(1) == chBackslash;
          s.emit(
            isEsc ? TokenKind.escape : TokenKind.string,
            s.pos + (isEsc ? 2 : 1),
          );
        }
      }
      return frame;
    }
    return _interpolating(s, frame, quote);
  }

  LexStateNode? _interpolating(
    TokenScanner s,
    LexStateNode frame,
    int quote,
  ) {
    while (!s.atEnd) {
      s.emit(
        TokenKind.string,
        s.scanUntil4(quote, chBackslash, chDollar, chOpenBrace),
      );
      if (s.atEnd) {
        break;
      }
      final c = s.current;
      final next = s.peek(1);
      if (c == quote) {
        s.emitLength(TokenKind.string, 1);
        return frame.parent;
      } else if (c == chBackslash) {
        s.emit(TokenKind.escape, _escapeEnd(s));
      } else if (c == chOpenBrace) {
        if (next == chDollar) {
          s.emitLength(TokenKind.interpolation, 1);
          return s.states.node(
            _interpolation,
            parent: frame,
            inner: s.states.node(_code),
          );
        }
        s.emitLength(TokenKind.string, 1);
      } else if (next == chOpenBrace) {
        s.emitLength(TokenKind.interpolation, 2);
        return s.states.node(
          _interpolation,
          parent: frame,
          inner: s.states.node(_code),
        );
      } else if (isIdentStartUnit(next)) {
        final end = s.scanIdentifier(s.pos + 1);
        s.emit(TokenKind.variable, end);
        if (s.current == chOpenBracket) {
          final close = _findCloseBracket(s, end);
          if (close > end + 1) {
            s
              ..emitLength(TokenKind.punctuation, 1)
              ..emit(TokenKind.string, close)
              ..emitLength(TokenKind.punctuation, 1);
          }
        } else if (s.startsWithAt('->', end) &&
            end + 2 < s.length &&
            isIdentStartUnit(s.unitAt(end + 2))) {
          s
            ..emitLength(TokenKind.operator, 2)
            ..emit(TokenKind.property, s.scanIdentifier());
        }
      } else {
        s.emitLength(TokenKind.string, 1);
      }
    }
    return frame;
  }

  LexStateNode? _interpolate(TokenScanner s, LexStateNode frame) {
    final next = s.embed(this, frame, _braces);
    if (identical(next, frame.parent)) {
      s.emitLength(TokenKind.interpolation, 1);
    }
    return next;
  }
}

/// End of the `#[...]` attribute at [TokenScanner.pos], matching nested
/// brackets and skipping strings; [TokenScanner.length] when it stays open.
int _attributeEnd(TokenScanner s) {
  final len = s.length;
  var depth = 0;
  var quote = 0;
  for (var i = s.pos + 1; i < len; i++) {
    final u = s.unitAt(i);
    if (quote != 0) {
      if (u == chBackslash) {
        i++;
      } else if (u == quote) {
        quote = 0;
      }
    } else if (u == chQuote || u == chDoubleQuote) {
      quote = u;
    } else if (u == chOpenBracket) {
      depth++;
    } else if (u == chCloseBracket && --depth == 0) {
      return i + 1;
    }
  }
  return len;
}

int _findCloseBracket(TokenScanner s, int from) {
  final limit = from + 40 < s.length ? from + 40 : s.length;
  for (var i = from; i < limit; i++) {
    if (s.unitAt(i) == chCloseBracket) {
      return i;
    }
  }
  return -1;
}

bool _hasBackslash(TokenScanner s, int from, int to) {
  for (var i = from; i < to; i++) {
    if (s.unitAt(i) == chBackslash) {
      return true;
    }
  }
  return false;
}

int _escapeEnd(TokenScanner s) {
  final from = s.pos + 1;
  final len = s.length;
  if (from >= len) {
    return len;
  }
  final u = s.unitAt(from);
  if (u == 0x78) {
    final end = s.scanFlags(charHex, from + 1);
    return end - from > 2 ? from + 3 : end;
  }
  if (u == 0x75 && from + 1 < len && s.unitAt(from + 1) == chOpenBrace) {
    final end = s.scanFlags(charHex, from + 2);
    return end < len && s.unitAt(end) == chCloseBrace ? end + 1 : from + 1;
  }
  if (isOctalUnit(u)) {
    final end = s.scanFlags(charOctal, from);
    return end - from > 3 ? from + 3 : end;
  }
  return s.characterEnd(from);
}

int _operatorEnd(TokenScanner s) {
  final c = s.current;
  if (c == chQuestion && s.startsWithAt('->', s.pos + 1)) {
    return s.pos + 3;
  }
  if (c == 0x2D && s.peek(1) == chGreater ||
      c == 0x3D && s.peek(1) == chGreater) {
    return s.pos + 2;
  }
  return s.pos + 1;
}

const _backtickUnit = 0x60;
