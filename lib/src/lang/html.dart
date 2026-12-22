/// HTML, XML, SVG, and Apple property/workspace markup language definition
/// and lexer.
library;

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
    if (state.isRoot && !s.isBalancedGuest && s.indexOfChar(_lt) < 0) {
      return StateId.root;
    }
    return lexLine(s, state);
  }

  @override
  StateId lexLine(TokenScanner s, StateId state) {
    var frame = s.states[state];
    while (!s.atEnd) {
      frame = switch (frame?.mode) {
        _comment => _until(s, frame!, '-->', TokenKind.comment),
        _cdata => _until(s, frame!, ']]>', TokenKind.string),
        _declaration => _until(s, frame!, '>', TokenKind.annotation),
        _tag => _inTag(s, frame!),
        _quoted => _quotedValue(s, frame!),
        _style => _styleValue(s, frame!),
        _content => _rawText(s, frame!),
        _ => _text(s),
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

  LexStateNode? _text(TokenScanner s) {
    while (!s.atEnd) {
      final c = s.current;
      final next = s.peek(1);
      if (c == _lt) {
        if (s.startsWith('<!--')) {
          s.emitLength(TokenKind.comment, 4);
          final at = s.indexOf('-->');
          s.emit(TokenKind.comment, at < 0 ? s.length : at + 3);
          if (at < 0) {
            return s.states.node(_comment);
          }
        } else if (s.startsWith('<![CDATA[')) {
          s.emitLength(TokenKind.string, 9);
          final at = s.indexOf(']]>');
          s.emit(TokenKind.string, at < 0 ? s.length : at + 3);
          if (at < 0) {
            return s.states.node(_cdata);
          }
        } else if (next == _bang || next == _question) {
          s.emitLength(TokenKind.annotation, 2);
          final at = s.indexOfChar(_gt);
          s.emit(TokenKind.annotation, at < 0 ? s.length : at + 1);
          if (at < 0) {
            return s.states.node(_declaration);
          }
        } else if (_isNameStart(next) ||
            next == _slash && _isNameStart(s.peek(2))) {
          return _openTag(s);
        } else {
          s.emitLength(TokenKind.plain, 1);
        }
      } else if (c == _amp) {
        final end = _referenceEnd(s, s.pos);
        if (end > 0) {
          s.emit(TokenKind.escape, end);
        } else {
          s.emitLength(TokenKind.plain, 1);
        }
      } else {
        s.emit(TokenKind.plain, s.scanUntil2(_lt, _amp));
      }
    }
    return null;
  }

  LexStateNode _openTag(TokenScanner s) {
    final closing = s.peek(1) == _slash;
    s.emitLength(TokenKind.punctuation, closing ? 2 : 1);
    final start = s.pos;
    final end = _scanNamePart(s, start);
    s.emit(TokenKind.tag, end);
    var flags = closing ? _closing : 0;
    if (!closing) {
      final element = _is(s, start, end, 'script')
          ? _script
          : _is(s, start, end, 'style')
          ? _styleElement
          : _is(s, start, end, 'textarea')
          ? _textarea
          : _is(s, start, end, 'title')
          ? _title
          : 0;
      flags |= element << _elementShift;
    }
    return s.states.node(_tag, flags: flags);
  }

  LexStateNode? _inTag(TokenScanner s, LexStateNode frame) {
    var flags = frame.flags;
    while (!s.atEnd) {
      final c = s.current;
      if (_isBlank(c)) {
        s.emit(TokenKind.plain, _scanBlank(s, s.pos));
      } else if (c == _gt) {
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
      } else if (c == _slash && s.peek(1) == _gt) {
        s.emitLength(TokenKind.punctuation, 2);
        return null;
      } else if (c == _lt) {
        return null;
      } else if (c == _eq) {
        s.emitLength(TokenKind.punctuation, 1);
        flags |= _pendingValue;
      } else if (flags & _pendingValue != 0 &&
          (c == _quote || c == _doubleQuote)) {
        flags &= ~_pendingValue;
        final attribute = (flags >> _attributeShift) & 3;
        if (attribute == _typeAttribute) {
          final close = s.indexOfChar(c, s.pos + 1);
          final kind = _scriptType(s, s.pos + 1, close < 0 ? s.length : close);
          flags = flags & ~(3 << _scriptShift) | kind << _scriptShift;
        }
        s.emitLength(TokenKind.string, 1);
        final tag = s.states.node(_tag, flags: flags);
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
      } else if (_isNameStart(c)) {
        final end = _scanNamePart(s, s.pos);
        final attribute = _is(s, s.pos, end, 'type')
            ? _typeAttribute
            : _is(s, s.pos, end, 'style')
            ? _styleAttribute
            : 0;
        flags =
            flags & ~((3 << _attributeShift) | _pendingValue) |
            attribute << _attributeShift;
        s.emit(TokenKind.attribute, end);
      } else {
        s.emitLength(TokenKind.plain, 1);
      }
    }
    return flags == frame.flags ? frame : frame.withFlags(flags);
  }

  LexStateNode? _quotedValue(TokenScanner s, LexStateNode frame) {
    final quote = frame.flags;
    while (!s.atEnd) {
      final c = s.current;
      if (c == quote) {
        s.emitLength(TokenKind.string, 1);
        return frame.parent;
      } else if (c == _amp) {
        final end = _referenceEnd(s, s.pos);
        if (end > 0) {
          s.emit(TokenKind.escape, end);
        } else {
          s.emitLength(TokenKind.string, 1);
        }
      } else {
        s.emit(TokenKind.string, s.scanUntil2(quote, _amp, s.pos + 1));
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
      if (s.current == _amp) {
        final end = _referenceEnd(s, s.pos);
        s.emit(
          end > 0 ? TokenKind.escape : TokenKind.plain,
          end > 0 ? end : s.pos + 1,
        );
      } else {
        final at = s.indexOfChar(_amp, s.pos + 1);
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
  if (s.unitAt(i) == _hash) {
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
    return s.unitAt(i) == _semicolon ? i + 1 : i;
  }
  final name = i;
  while (isAlphaUnit(s.unitAt(i)) || isDigitUnit(s.unitAt(i))) {
    i++;
  }
  return i > name && s.unitAt(i) == _semicolon ? i + 1 : 0;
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
  final len = s.length;
  var i = from;
  while (i < len && _isNamePart(s.unitAt(i))) {
    i++;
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
    unit == 0x20 ||
    unit == 0x09 ||
    unit == 0x0A ||
    unit == 0x0D ||
    unit == 0x0C;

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
    unit != _gt &&
    unit != _lt &&
    unit != _quote &&
    unit != _doubleQuote &&
    unit != _eq &&
    unit != 0x60;

const _lt = 0x3C;
const _gt = 0x3E;
const _eq = 0x3D;
const _slash = 0x2F;
const _bang = 0x21;
const _question = 0x3F;
const _amp = 0x26;
const _hash = 0x23;
const _semicolon = 0x3B;
const _quote = 0x27;
const _doubleQuote = 0x22;
