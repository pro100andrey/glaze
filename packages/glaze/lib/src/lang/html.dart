/// HTML, XML, SVG, and Apple property/workspace markup language definition
/// and lexer.
library;

import '../kernel/ascii.dart';
import '../kernel/char_table.dart';
import '../kernel/language.dart';
import '../kernel/scanner.dart';
import '../kernel/state_table.dart';
import '../kernel/token.dart';
import 'css.dart';
import 'javascript.dart';
import 'json.dart';

/// HTML, XML, SVG, and Xcode XML files: tags, attributes, entities, comments,
/// declarations, CDATA, inline `style="..."` CSS, `<style>` CSS blocks, and
/// `<script>` JavaScript / JSON blocks.
const htmlLanguage = Language(
  name: 'html',
  aliases: ['htm', 'xhtml', 'xml', 'svg', 'plist'],
  extensions: [
    'html',
    'htm',
    'xhtml',
    'xml',
    'svg',
    'plist',
    'xib',
    'storyboard',
    'xsl',
    'xslt',
    'xsd',
    'csproj',
    'entitlements',
    'xcscheme',
    'xcworkspacedata',
    'xcsettings',
  ],
  lexer: _HtmlLexer(),
);

const _comment = 0;
const _cdata = 1;
const _declaration = 2;
const _tag = 3;
const _quoted = 4; // flags: quote unit
const _style = 5; // flags: quote unit
const _content = 6; // text: element name; flags: script kind

const _closing = 1;
const _pendingValue = 2;
const _elementShift = 4;
const _attributeShift = 7;
const _scriptShift = 9;

const _script = 1;
const _styleElement = 2;
const _textarea = 3;
const _title = 4;

const _typeAttribute = 1;
const _styleAttribute = 2;

const _javascript = 0;
const _json = 1;
const _otherScript = 2;

const _endScript = _EndTag();
const _endQuote = _EndQuote();

final class _HtmlLexer extends Lexer {
  const _HtmlLexer();

  @override
  StateId skipLine(TokenScanner s, StateId state) {
    if (state.isRoot && !s.isBalancedGuest && s.indexOfChar(chLess) < 0) {
      return StateId.root;
    }
    return _lex(s, state, skip: true);
  }

  @override
  StateId lexLine(TokenScanner s, StateId state) => _lex(s, state, skip: false);

  StateId _lex(TokenScanner s, StateId state, {required bool skip}) {
    var frame = s.states[state];
    while (!s.atEnd) {
      frame = switch (frame?.mode) {
        _comment => _until(s, frame!, '-->', TokenKind.comment),
        _cdata => _until(s, frame!, ']]>', TokenKind.string),
        _declaration => _until(s, frame!, '>', TokenKind.annotation),
        _tag => _inTagInline(s, frame!.flags, frame, skip: skip),
        _quoted => _quotedValue(s, frame!),
        _style => _styleValue(s, frame!),
        _content => _rawText(s, frame!),
        _ => _text(s, skip: skip),
      };
    }
    return s.states.idOf(frame);
  }

  LexStateNode? _until(
    TokenScanner s,
    LexStateNode frame,
    String close,
    TokenKind kind,
  ) {
    final at = s.indexOf(close);
    s.emit(kind, at < 0 ? s.length : at + close.length);
    return at < 0 ? frame : frame.parent;
  }

  LexStateNode? _text(TokenScanner s, {required bool skip}) {
    while (!s.atEnd) {
      final c = s.current;
      final next = s.peek(1);
      if (c == chLess) {
        if (next == chBang && s.startsWith('<!--')) {
          s.emitLength(TokenKind.comment, 4);
          final at = s.indexOf('-->');
          s.emit(TokenKind.comment, at < 0 ? s.length : at + 3);
          if (at < 0) {
            return s.states.node(_comment);
          }
        } else if (next == chBang && s.startsWith('<![CDATA[')) {
          s.emitLength(TokenKind.string, 9);
          final at = s.indexOf(']]>');
          s.emit(TokenKind.string, at < 0 ? s.length : at + 3);
          if (at < 0) {
            return s.states.node(_cdata);
          }
        } else if (next == chBang || next == chQuestion) {
          s.emitLength(TokenKind.annotation, 2);
          final at = s.indexOfChar(chGreater);
          s.emit(TokenKind.annotation, at < 0 ? s.length : at + 1);
          if (at < 0) {
            return s.states.node(_declaration);
          }
        } else if (_isNameStart(next) ||
            next == chSlash && _isNameStart(s.peek(2))) {
          final nextFrame = _openTag(s, skip: skip);
          if (nextFrame != null) {
            return nextFrame;
          }
        } else {
          s.emitLength(TokenKind.plain, 1);
        }
      } else if (!skip && c == chAmp) {
        final end = _referenceEnd(s, s.pos);
        if (end > 0) {
          s.emit(TokenKind.escape, end);
        } else {
          s.emitLength(TokenKind.plain, 1);
        }
      } else {
        final int end;
        if (skip) {
          final at = s.indexOfChar(chLess);
          end = at < 0 ? s.length : at;
        } else {
          end = s.scanUntil2(chLess, chAmp);
        }
        s.emit(TokenKind.plain, end);
      }
    }
    return null;
  }

  LexStateNode? _openTag(TokenScanner s, {required bool skip}) {
    final closing = s.peek(1) == chSlash;
    s.emitLength(TokenKind.punctuation, closing ? 2 : 1);
    final start = s.pos;
    final end = _scanNamePart(s, start);
    s.emit(TokenKind.tag, end);
    var flags = closing ? _closing : 0;
    if (!closing) {
      final len = end - start;
      final element = len == 6 && _is(s, start, end, 'script')
          ? _script
          : len == 5 && _is(s, start, end, 'style')
          ? _styleElement
          : len == 8 && _is(s, start, end, 'textarea')
          ? _textarea
          : len == 5 && _is(s, start, end, 'title')
          ? _title
          : 0;
      flags |= element << _elementShift;
    }
    return _inTagInline(s, flags, null, skip: skip);
  }

  LexStateNode? _inTagInline(
    TokenScanner s,
    int initialFlags,
    LexStateNode? existing, {
    required bool skip,
  }) {
    var flags = initialFlags;
    while (!s.atEnd) {
      final c = s.current;
      if (_isBlank(c)) {
        s.emit(TokenKind.plain, _scanBlank(s, s.pos));
      } else if (flags & _pendingValue == 0 && _isNameStart(c)) {
        final start = s.pos;
        final end = _scanNamePart(s, start);
        final len = end - start;
        final attribute = len == 4 && _is(s, start, end, 'type')
            ? _typeAttribute
            : len == 5 && _is(s, start, end, 'style')
            ? _styleAttribute
            : 0;
        flags = flags & ~(3 << _attributeShift) | attribute << _attributeShift;
        s.emit(TokenKind.attribute, end);
      } else if (c == chGreater) {
        s.emitLength(TokenKind.punctuation, 1);
        final element = (flags >> _elementShift) & 7;
        if (flags & _closing != 0 || element == 0) {
          return null;
        }
        return s.states.node(
          _content,
          flags: element == _script ? (flags >> _scriptShift) & 3 : 0,
          text: switch (element) {
            _script => 'script',
            _styleElement => 'style',
            _textarea => 'textarea',
            _ => 'title',
          },
        );
      } else if (c == chSlash && s.peek(1) == chGreater) {
        s.emitLength(TokenKind.punctuation, 2);
        return null;
      } else if (c == chLess) {
        return null;
      } else if (c == chEquals) {
        s.emitLength(TokenKind.punctuation, 1);
        flags |= _pendingValue;
      } else if (flags & _pendingValue != 0 &&
          (c == chQuote || c == chDoubleQuote)) {
        flags &= ~_pendingValue;
        final attribute = (flags >> _attributeShift) & 3;
        final close = s.indexOfChar(c, s.pos + 1);
        if (attribute == _typeAttribute) {
          final kind = _scriptType(s, s.pos + 1, close < 0 ? s.length : close);
          flags = flags & ~(3 << _scriptShift) | kind << _scriptShift;
        }
        if (attribute != _styleAttribute && close >= 0) {
          // Same-line quoted attribute: emit inline with zero LexStateNode.
          if (skip) {
            s.emit(TokenKind.string, close + 1);
          } else {
            final firstAmp = s.indexOfChar(chAmp, s.pos + 1);
            if (firstAmp < 0 || firstAmp >= close) {
              s.emit(TokenKind.string, close + 1);
              continue;
            }
            s.emit(TokenKind.string, firstAmp);
            while (s.pos < close) {
              if (s.current == chAmp) {
                final refEnd = _referenceEnd(s, s.pos);
                if (refEnd > 0 && refEnd <= close) {
                  s.emit(TokenKind.escape, refEnd);
                } else {
                  s.emitLength(TokenKind.string, 1);
                }
              } else {
                final nextAmp = s.indexOfChar(chAmp, s.pos + 1);
                s.emit(
                  TokenKind.string,
                  nextAmp >= 0 && nextAmp < close ? nextAmp : close,
                );
              }
            }
            s.emitLength(TokenKind.string, 1);
          }
          continue;
        }
        s.emitLength(TokenKind.string, 1);
        final tag = existing != null && flags == existing.flags
            ? existing
            : s.states.node(_tag, flags: flags);
        return s.states.node(
          attribute == _styleAttribute ? _style : _quoted,
          flags: c,
          parent: tag,
        );
      } else if (flags & _pendingValue != 0 && _isUnquoted(c)) {
        final end = _scanUnquoted(s, s.pos);
        if (((flags >> _attributeShift) & 3) == _typeAttribute) {
          flags =
              flags & ~(3 << _scriptShift) |
              _scriptType(s, s.pos, end) << _scriptShift;
        }
        s.emit(TokenKind.string, end);
        flags &= ~_pendingValue;
      } else {
        s.emitLength(TokenKind.plain, 1);
      }
    }
    return existing != null && flags == existing.flags
        ? existing
        : s.states.node(_tag, flags: flags);
  }

  LexStateNode? _quotedValue(TokenScanner s, LexStateNode frame) {
    final quote = frame.flags;
    while (!s.atEnd) {
      final c = s.current;
      if (c == quote) {
        s.emitLength(TokenKind.string, 1);
        return frame.parent;
      } else if (c == chAmp) {
        final end = _referenceEnd(s, s.pos);
        if (end > 0) {
          s.emit(TokenKind.escape, end);
        } else {
          s.emitLength(TokenKind.string, 1);
        }
      } else {
        s.emit(TokenKind.string, s.scanUntil2(quote, chAmp, s.pos + 1));
      }
    }
    return frame;
  }

  LexStateNode? _styleValue(TokenScanner s, LexStateNode frame) {
    final next = s.embed(const CssLexer(declarations: true), frame, _endQuote);
    if (identical(next, frame.parent)) {
      s.emitLength(TokenKind.string, 1);
    }
    return next;
  }

  LexStateNode? _rawText(TokenScanner s, LexStateNode frame) {
    final lexer = switch (frame.text) {
      'script' => switch (frame.flags) {
        _javascript => javascriptLanguage.lexer,
        _json => jsonLanguage.lexer,
        _ => const _Verbatim(),
      },
      'style' => cssLanguage.lexer,
      _ => const _Text(),
    };
    return s.embed(lexer, frame, _endScript);
  }
}

final class _EndTag extends RawEmbedExit {
  const _EndTag();

  @override
  int findExit(TokenScanner s, int from, int limit, LexStateNode hostFrame) {
    final name = hostFrame.text;
    var i = from;
    while (true) {
      i = s.indexFrom('</', i);
      if (i < 0 || i >= limit) {
        return limit;
      }
      final end = i + 2 + name.length;
      if (end <= limit && _is(s, i + 2, end, name)) {
        if (end == s.length || !_isNamePart(s.unitAt(end))) {
          return i;
        }
      }
      i += 2;
    }
  }
}

final class _EndQuote extends RawEmbedExit {
  const _EndQuote();

  @override
  int findExit(TokenScanner s, int from, int limit, LexStateNode hostFrame) {
    final at = s.indexOfChar(hostFrame.flags, from);
    return at < 0 || at >= limit ? limit : at;
  }
}

final class _Text extends Lexer {
  const _Text();

  @override
  StateId lexLine(TokenScanner s, StateId state) {
    while (!s.atEnd) {
      if (s.current == chAmp) {
        final end = _referenceEnd(s, s.pos);
        s.emit(
          end > 0 ? TokenKind.escape : TokenKind.plain,
          end > 0 ? end : s.pos + 1,
        );
      } else {
        final at = s.indexOfChar(chAmp, s.pos + 1);
        s.emit(TokenKind.plain, at < 0 ? s.length : at);
      }
    }
    return StateId.root;
  }
}

final class _Verbatim extends Lexer {
  const _Verbatim();

  @override
  StateId lexLine(TokenScanner s, StateId state) => StateId.root;
}

int _scriptType(TokenScanner s, int from, int to) {
  var start = from;
  var end = to;
  while (start < end && _isBlank(s.unitAt(start))) {
    start++;
  }
  while (end > start && _isBlank(s.unitAt(end - 1))) {
    end--;
  }
  for (final name in const [
    '',
    'module',
    'text/javascript',
    'application/javascript',
    'text/ecmascript',
    'application/ecmascript',
  ]) {
    if (_is(s, start, end, name)) {
      return _javascript;
    }
  }
  for (final name in const [
    'application/json',
    'application/ld+json',
    'importmap',
    'speculationrules',
  ]) {
    if (_is(s, start, end, name)) {
      return _json;
    }
  }
  return _otherScript;
}

bool _is(TokenScanner s, int from, int to, String lower) =>
    to - from == lower.length && s.hasLowerAt(lower, from);

int _referenceEnd(TokenScanner s, int at) {
  var i = at + 1;
  if (s.unitAt(i) == chHash) {
    i++;
    final hex = foldAscii(s.unitAt(i)) == 0x78;
    if (hex) {
      i++;
    }
    final digits = i;
    while (hex ? isHexUnit(s.unitAt(i)) : isDigitUnit(s.unitAt(i))) {
      i++;
    }
    if (i == digits) {
      return 0;
    }
    return s.unitAt(i) == chSemicolon ? i + 1 : i;
  }
  final name = i;
  while (isAlphaUnit(s.unitAt(i)) || isDigitUnit(s.unitAt(i))) {
    i++;
  }
  return i > name && s.unitAt(i) == chSemicolon ? i + 1 : 0;
}

int _scanBlank(TokenScanner s, int from) {
  final len = s.length;
  var i = from;
  while (i < len && _isBlank(s.unitAt(i))) {
    i++;
  }
  return i;
}

int _scanNamePart(TokenScanner s, int from) {
  // Every name unit that is not an identifier unit is one of `-`, `.` and `:`.
  var i = s.scanFlags(charIdentPart, from);
  while (_isNamePart(s.unitAt(i))) {
    i = s.scanFlags(charIdentPart, i + 1);
  }
  return i;
}

int _scanUnquoted(TokenScanner s, int from) {
  final len = s.length;
  var i = from;
  while (i < len && _isUnquoted(s.unitAt(i))) {
    i++;
  }
  return i;
}

bool _isBlank(int unit) =>
    unit <= 0x20 &&
    (unit == 0x20 ||
        unit == 0x09 ||
        unit == 0x0A ||
        unit == 0x0D ||
        unit == 0x0C);

bool _isNameStart(int unit) =>
    isAlphaUnit(unit) || unit == 0x5F || unit >= 0x80;

bool _isNamePart(int unit) =>
    _isNameStart(unit) ||
    isDigitUnit(unit) ||
    unit == 0x2D ||
    unit == 0x2E ||
    unit == 0x3A;

bool _isUnquoted(int unit) =>
    !_isBlank(unit) &&
    unit != chGreater &&
    unit != chLess &&
    unit != chQuote &&
    unit != chDoubleQuote &&
    unit != chEquals &&
    unit != 0x60;
