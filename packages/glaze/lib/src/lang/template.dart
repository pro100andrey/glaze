/// Jinja/Twig/Liquid and Handlebars/Mustache HTML template lexers.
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

/// Jinja, Twig, Nunjucks, Django, and Liquid HTML templates: embeds HTML
/// markup outside `{# ... #}` comments, `{% ... %}` tag blocks, and
/// `{{ ... }}` expression blocks.
const jinjaLanguage = Language(
  name: 'jinja',
  aliases: ['jinja2', 'j2', 'twig', 'django', 'njk', 'nunjucks', 'liquid'],
  extensions: ['j2', 'jinja', 'jinja2', 'twig', 'njk', 'liquid'],
  editing: EditingData(
    blockComment: (open: '{#', close: '#}'),
    quotes: '"\'',
  ),
  lexer: _JinjaLexer(),
);

/// Handlebars and Mustache HTML templates: embeds HTML markup outside
/// `{{!-- ... --}}` / `{{! ... }}` comments and `{{{ ... }}}` / `{{ ... }}`
/// mustache blocks.
const handlebarsLanguage = Language(
  name: 'handlebars',
  aliases: ['hbs', 'mustache'],
  extensions: ['hbs', 'handlebars', 'mustache'],
  editing: EditingData(
    blockComment: (open: '{{!--', close: '--}}'),
    quotes: '"\'',
  ),
  lexer: _HandlebarsLexer(),
);

const _html = 1; // inner: htmlLanguage guest state
const _jinjaComment = 2; // inner: saved HTML state
// flags: 1 for `{%`, 2 for `{{` | open braces << 2; inner: saved HTML state
const _jinjaTag = 3;
const _hbsBlockComment = 4; // inner: saved HTML state
const _hbsComment = 5; // inner: saved HTML state
const _hbsExpr = 6; // flags: 1 for `{{{`, 0 for `{{`; inner: saved HTML state
const _jinjaRaw =
    7; // flags: 1 for raw, 2 for verbatim; inner: saved HTML state

const RawEmbedExit _jinjaOpenExit = _JinjaOpenExit();
const RawEmbedExit _hbsOpenExit = _HbsOpenExit();

final class _JinjaOpenExit extends RawEmbedExit {
  const _JinjaOpenExit();

  @override
  int findExit(TokenScanner s, int from, int limit, LexStateNode hostFrame) {
    var i = from;
    while (i + 1 < limit) {
      final at = s.indexOfChar(chOpenBrace, i);
      if (at < 0 || at + 1 >= limit) {
        return limit;
      }
      final next = s.unitAt(at + 1);
      if (next == chOpenBrace || next == chPercent || next == chHash) {
        return at;
      }
      i = at + 1;
    }
    return limit;
  }
}

final class _HbsOpenExit extends RawEmbedExit {
  const _HbsOpenExit();

  @override
  int findExit(TokenScanner s, int from, int limit, LexStateNode hostFrame) {
    var i = from;
    while (i + 1 < limit) {
      final at = s.scanUntil2(chOpenBrace, chBackslash, i);
      if (at >= limit) {
        return limit;
      }
      if (s.unitAt(at) == chBackslash && s.startsWithAt('{{', at + 1)) {
        return at;
      }
      if (s.unitAt(at) == chOpenBrace && s.unitAt(at + 1) == chOpenBrace) {
        return at;
      }
      i = at + 1;
    }
    return limit;
  }
}

const _kwBit = 1;
const _constBit = 2;

final _jinjaWords = WordTable.combine([
  (
    'if elif elsif else endif unless endunless case when endcase for in '
            'endfor tablerow endtablerow block endblock extends include import '
            'from as with without context macro endmacro call endcall filter '
            'endfilter set endset assign capture endcapture raw endraw '
            'verbatim endverbatim autoescape endautoescape trans endtrans is '
            'not and or recursive'
        .split(' '),
    _kwBit,
  ),
  (const ['true', 'false', 'True', 'False', 'none', 'None', 'null'], _constBit),
]);

final _hbsWords = WordTable.combine([
  (
    const ['if', 'unless', 'each', 'with', 'else', 'lookup', 'log'],
    _kwBit,
  ),
  (const ['true', 'false', 'null', 'undefined', 'this'], _constBit),
]);

final class _JinjaLexer extends Lexer {
  const _JinjaLexer();

  @override
  StateId skipLine(TokenScanner s, StateId state) {
    if (state.isRoot &&
        !s.isBalancedGuest &&
        s.scanUntil2(chOpenBrace, chLess) >= s.length) {
      return StateId.root;
    }
    return lexLine(s, state);
  }

  @override
  StateId lexLine(TokenScanner s, StateId state) {
    var frame = s.states[state];
    if (s.atEnd && (frame == null || frame.mode == _html)) {
      return s.states.idOf(_embedHtml(s, frame, _jinjaOpenExit));
    }
    while (!s.atEnd) {
      if (frame != null && frame.mode == _jinjaComment) {
        frame = _closeComment(s, frame, '#}');
        continue;
      }
      if (frame != null && frame.mode == _jinjaRaw) {
        frame = _lexJinjaRaw(s, frame);
        continue;
      }
      if (frame != null && frame.mode == _jinjaTag) {
        frame = _lexJinjaTag(s, frame);
        continue;
      }
      final c = s.current;
      if (c == chOpenBrace) {
        final next = s.peek(1);
        if (next == chHash) {
          s.emitLength(TokenKind.comment, 2);
          frame = _closeComment(
            s,
            s.states.node(_jinjaComment, inner: frame?.inner),
            '#}',
          );
          continue;
        }
        if (next == chPercent || next == chOpenBrace) {
          final isExpr = next == chOpenBrace;
          final trim = s.peek(2) == chMinus || s.peek(2) == chPlus;
          s.emitLength(TokenKind.interpolation, trim ? 3 : 2);
          frame = _lexJinjaTag(
            s,
            s.states.node(
              _jinjaTag,
              flags: isExpr ? 2 : 1,
              inner: frame?.inner,
            ),
          );
          continue;
        }
      }
      frame = _embedHtml(s, frame, _jinjaOpenExit);
    }
    return s.states.idOf(frame);
  }

  static LexStateNode? _lexJinjaTag(TokenScanner s, LexStateNode frame) {
    final isExpr = (frame.flags & 3) == 2;
    // Dict braces open in `{{ ... }}`, where `}}` may close two of them.
    var braces = frame.flags >> 2;
    final closeChar = isExpr ? chCloseBrace : chPercent;
    var afterPipe = false;
    var rawKind = 0;
    var otherTokens = false;
    while (!s.atEnd) {
      final c = s.current;
      if (isBlankUnit(c)) {
        s.emit(TokenKind.plain, s.skipBlanks());
      } else if ((c == chMinus || c == chPlus) &&
          s.peek(1) == closeChar &&
          s.peek(2) == chCloseBrace) {
        s.emitLength(TokenKind.interpolation, 3);
        if (!isExpr && !otherTokens && rawKind != 0) {
          return s.states.node(_jinjaRaw, flags: rawKind, inner: frame.inner);
        }
        return _htmlState(s, frame.inner);
      } else if (isExpr && c == chOpenBrace) {
        s.emitLength(TokenKind.punctuation, 1);
        if (braces < StateTable.maxDepth) {
          braces++;
        }
        afterPipe = false;
      } else if (c == chCloseBrace &&
          braces > 0 &&
          // A last `}}` ends the expression even with a brace left open.
          (braces > 1 ||
              s.peek(1) != chCloseBrace ||
              s.peek(2) == chCloseBrace)) {
        s.emitLength(TokenKind.punctuation, 1);
        braces--;
        afterPipe = false;
      } else if (c == closeChar && s.peek(1) == chCloseBrace) {
        s.emitLength(TokenKind.interpolation, 2);
        if (!isExpr && !otherTokens && rawKind != 0) {
          return s.states.node(_jinjaRaw, flags: rawKind, inner: frame.inner);
        }
        return _htmlState(s, frame.inner);
      } else if (c == chDoubleQuote || c == chQuote) {
        _inlineQuoted(s, c);
        afterPipe = false;
        otherTokens = true;
      } else if (c == chBar) {
        s.emitLength(TokenKind.operator, 1);
        afterPipe = true;
        otherTokens = true;
      } else if (isDigitUnit(c)) {
        s.emit(TokenKind.number, s.numberEnd());
        afterPipe = false;
        otherTokens = true;
      } else if (isIdentStartUnit(c)) {
        final start = s.pos;
        final end = s.scanWord();
        final tag = s.lookupLastWord(_jinjaWords, start, end);
        if (!isExpr && !otherTokens && rawKind == 0) {
          if (end - start == 3 && s.startsWithAt('raw', start)) {
            rawKind = 1;
          } else if (end - start == 8 && s.startsWithAt('verbatim', start)) {
            rawKind = 2;
          } else {
            otherTokens = true;
          }
        } else {
          otherTokens = true;
        }
        if (afterPipe || s.unitAt(s.skipBlanks(end)) == chOpenParen) {
          s.emit(TokenKind.function, end);
        } else if ((tag & _kwBit) != 0) {
          s.emit(TokenKind.keyword, end);
        } else if ((tag & _constBit) != 0) {
          s.emit(TokenKind.constant, end);
        } else {
          s.emit(TokenKind.variable, end);
        }
        afterPipe = false;
      } else if (c < 128 && (asciiFlags[c] & charCOp) != 0) {
        s.emitLength(TokenKind.operator, 1);
        afterPipe = false;
        otherTokens = true;
      } else if (c < 128 && (asciiFlags[c] & charCPunct) != 0 ||
          c == chOpenBrace ||
          c == chCloseBrace) {
        s.emitLength(TokenKind.punctuation, 1);
        otherTokens = true;
      } else {
        s.emit(TokenKind.plain, s.characterEnd(s.pos));
        otherTokens = true;
      }
    }
    return isExpr ? frame.withFlags(braces << 2 | 2) : frame;
  }

  static LexStateNode? _lexJinjaRaw(TokenScanner s, LexStateNode frame) {
    final target = frame.flags == 1 ? 'endraw' : 'endverbatim';
    final len = s.length;
    var i = s.pos;
    while (i + 1 < len) {
      final at = s.indexFrom('{%', i);
      if (at < 0) {
        break;
      }
      var p = at + 2;
      var openLen = 2;
      if (p < len && (s.unitAt(p) == chMinus || s.unitAt(p) == chPlus)) {
        p++;
        openLen = 3;
      }
      final kwStart = s.skipBlanks(p);
      if (s.startsWithAt(target, kwStart)) {
        final kwEnd = kwStart + target.length;
        final afterKw = s.skipBlanks(kwEnd);
        var closeEnd = -1;
        if (afterKw + 1 < len &&
            s.unitAt(afterKw) == chPercent &&
            s.unitAt(afterKw + 1) == chCloseBrace) {
          closeEnd = afterKw + 2;
        } else if (afterKw + 2 < len &&
            (s.unitAt(afterKw) == chMinus || s.unitAt(afterKw) == chPlus) &&
            s.unitAt(afterKw + 1) == chPercent &&
            s.unitAt(afterKw + 2) == chCloseBrace) {
          closeEnd = afterKw + 3;
        }
        if (closeEnd >= 0) {
          s
            ..emit(TokenKind.plain, at)
            ..emitLength(TokenKind.interpolation, openLen)
            ..emit(TokenKind.plain, kwStart)
            ..emit(TokenKind.keyword, kwEnd)
            ..emit(TokenKind.plain, afterKw)
            ..emit(TokenKind.interpolation, closeEnd);
          return _htmlState(s, frame.inner);
        }
      }
      i = at + 2;
    }
    s.emitRest(TokenKind.plain);
    return frame;
  }
}

final class _HandlebarsLexer extends Lexer {
  const _HandlebarsLexer();

  @override
  StateId skipLine(TokenScanner s, StateId state) {
    if (state.isRoot &&
        !s.isBalancedGuest &&
        s.scanUntil2(chOpenBrace, chLess) >= s.length) {
      return StateId.root;
    }
    return lexLine(s, state);
  }

  @override
  StateId lexLine(TokenScanner s, StateId state) {
    var frame = s.states[state];
    if (s.atEnd && (frame == null || frame.mode == _html)) {
      return s.states.idOf(_embedHtml(s, frame, _hbsOpenExit));
    }
    while (!s.atEnd) {
      if (frame != null && frame.mode == _hbsBlockComment) {
        frame = _closeComment(s, frame, '--}}');
        continue;
      }
      if (frame != null && frame.mode == _hbsComment) {
        frame = _closeComment(s, frame, '}}');
        continue;
      }
      if (frame != null && frame.mode == _hbsExpr) {
        frame = _lexHbsExpr(s, frame);
        continue;
      }
      final c = s.current;
      if (c == chBackslash && s.startsWith(r'\{{')) {
        s.emitLength(TokenKind.escape, 3);
        continue;
      }
      if (c == chOpenBrace && s.peek(1) == chOpenBrace) {
        if (s.startsWith('{{!--')) {
          s.emitLength(TokenKind.comment, 5);
          frame = _closeComment(
            s,
            s.states.node(_hbsBlockComment, inner: frame?.inner),
            '--}}',
          );
          continue;
        }
        if (s.startsWith('{{!')) {
          s.emitLength(TokenKind.comment, 3);
          frame = _closeComment(
            s,
            s.states.node(_hbsComment, inner: frame?.inner),
            '}}',
          );
          continue;
        }
        final triple = s.peek(2) == chOpenBrace;
        var openLen = triple ? 3 : 2;
        if (!triple && s.peek(2) == chTilde) {
          openLen = 3;
        }
        s.emitLength(TokenKind.interpolation, openLen);
        frame = _lexHbsExpr(
          s,
          s.states.node(
            _hbsExpr,
            flags: triple ? 1 : 0,
            inner: frame?.inner,
          ),
        );
        continue;
      }
      frame = _embedHtml(s, frame, _hbsOpenExit);
    }
    return s.states.idOf(frame);
  }

  static LexStateNode? _lexHbsExpr(TokenScanner s, LexStateNode frame) {
    final triple = frame.flags == 1;
    var afterBlock = false;
    while (!s.atEnd) {
      final c = s.current;
      if (isBlankUnit(c)) {
        s.emit(TokenKind.plain, s.skipBlanks());
      } else if (triple && s.startsWith('}}}')) {
        s.emitLength(TokenKind.interpolation, 3);
        return _htmlState(s, frame.inner);
      } else if (!triple && s.startsWith('~}}')) {
        s.emitLength(TokenKind.interpolation, 3);
        return _htmlState(s, frame.inner);
      } else if (!triple && s.startsWith('}}')) {
        s.emitLength(TokenKind.interpolation, 2);
        return _htmlState(s, frame.inner);
      } else if (c == chHash || c == chSlash || c == chGreater) {
        s.emitLength(TokenKind.punctuation, 1);
        afterBlock = true;
      } else if (c == chAt && isIdentStartUnit(s.peek(1))) {
        s.emit(TokenKind.variable, s.scanIdentifier(s.pos + 1));
        afterBlock = false;
      } else if (c == chDoubleQuote || c == chQuote) {
        _inlineQuoted(s, c);
        afterBlock = false;
      } else if (isDigitUnit(c)) {
        s.emit(TokenKind.number, s.numberEnd());
        afterBlock = false;
      } else if (isIdentStartUnit(c)) {
        final start = s.pos;
        final end = s.scanWord();
        final tag = s.lookupLastWord(_hbsWords, start, end);
        if (s.unitAt(s.skipBlanks(end)) == chEquals) {
          s.emit(TokenKind.attribute, end);
        } else if (afterBlock || (tag & _kwBit) != 0) {
          s.emit(TokenKind.keyword, end);
        } else if ((tag & _constBit) != 0) {
          s.emit(TokenKind.constant, end);
        } else {
          s.emit(TokenKind.variable, end);
        }
        afterBlock = false;
      } else if (c == chEquals) {
        s.emitLength(TokenKind.operator, 1);
      } else {
        s.emit(TokenKind.plain, s.characterEnd(s.pos));
      }
    }
    return frame;
  }
}

LexStateNode? _htmlState(TokenScanner s, LexStateNode? inner) =>
    inner == null ? null : s.states.node(_html, inner: inner);

LexStateNode? _embedHtml(
  TokenScanner s,
  LexStateNode? frame,
  RawEmbedExit exit,
) {
  final host = frame ?? s.states.node(_html);
  final next = s.embed(htmlLanguage.lexer, host, exit);
  final inner = s.suspended != null ? s.suspended!.inner : next?.inner;
  return _htmlState(s, inner);
}

LexStateNode? _closeComment(
  TokenScanner s,
  LexStateNode frame,
  String close,
) {
  final at = s.indexOf(close);
  if (at < 0) {
    s.emitRest(TokenKind.comment);
    return frame;
  }
  s.emit(TokenKind.comment, at + close.length);
  return _htmlState(s, frame.inner);
}

void _inlineQuoted(TokenScanner s, int quote) {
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
