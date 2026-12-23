/// Vue, Svelte, and Astro single-file component language definitions and lexer.
library;

import '../kernel/ascii.dart';
import '../kernel/char_table.dart';
import '../kernel/editing.dart';
import '../kernel/language.dart';
import '../kernel/scanner.dart';
import '../kernel/state_table.dart';
import '../kernel/token.dart';
import 'css.dart';
import 'javascript.dart';

/// Vue single-file components (`.vue`): `<template>` markup with `{{ ... }}`
/// mustache interpolation, `v-*` / `@event` / `:prop` directives, `<script>`
/// (JS/TS), `<style>` (CSS), and HTML comments.
const vueLanguage = Language(
  name: 'vue',
  extensions: ['vue'],
  editing: _componentEditing,
  lexer: _SfcLexer(isVue: true),
);

/// Svelte and Astro components (`.svelte`, `.astro`): Astro `---` TypeScript
/// frontmatter, `{#if}` / `{:else}` / `{/if}` / `{@html}` / `{expr}` template
/// blocks, `bind:*` / `on:*` directives, `<script>` (JS/TS), and `<style>`
/// (CSS).
const svelteLanguage = Language(
  name: 'svelte',
  aliases: ['astro'],
  extensions: ['svelte', 'astro'],
  editing: _componentEditing,
  lexer: _SfcLexer(isVue: false),
);

// The markers of the markup, not of the script and style blocks.
const _componentEditing = EditingData(
  blockComment: (open: '<!--', close: '-->'),
  quotes: '"\'`',
);

const _comment = 0;
const _frontmatter = 1;
const _tag = 2;
const _quoted = 3; // flags: quote unit
const _rawScript = 4; // flags: 1 for TypeScript, 2 for TSX
const _rawStyle = 5; // flags: 1 for SCSS and Less
const _expr = 6; // flags: brace balance; inner: JS/TS state

const _closingBit = 1;
const _scriptBit = 2;
const _styleBit = 4;
const _tsBit = 8;
const _langAttrBit = 16;
const _pendingValBit = 32;
const _tsxBit = 64;
const _scssBit = 128;
const _mustache = 7; // flags: brace balance; inner: JS state

const _braces = BalancedEmbedExit(
  openChar: chOpenBrace,
  closeChar: chCloseBrace,
);
const _endFrontmatter = _FrontmatterExit();
const _endScript = _TagExit('script');
const _endStyle = _TagExit('style');

final class _SfcLexer extends Lexer {
  const _SfcLexer({required this.isVue});

  final bool isVue;

  @override
  StateId skipLine(TokenScanner s, StateId state) {
    if (state.isRoot &&
        !s.isBalancedGuest &&
        (isVue || !s.isFirstLine || !s.startsWith('---')) &&
        s.scanUntil2(chLess, chOpenBrace) == s.length) {
      return StateId.root;
    }
    return lexLine(s, state);
  }

  @override
  StateId lexLine(TokenScanner s, StateId state) {
    var frame = s.states[state];
    while (!s.atEnd) {
      frame = switch (frame?.mode) {
        _comment => _inComment(s, frame!),
        _frontmatter => _inFrontmatter(s, frame!),
        _tag => _inTag(s, frame!),
        _quoted => _inQuoted(s, frame!),
        _rawScript => _inRaw(s, frame!, _endScript, isStyle: false),
        _rawStyle => _inRaw(s, frame!, _endStyle, isStyle: true),
        _expr => _inExpr(s, frame!, doubleClose: false),
        _mustache => _inExpr(s, frame!, doubleClose: true),
        _ => _markup(s),
      };
    }
    return s.states.idOf(frame);
  }

  LexStateNode? _inComment(TokenScanner s, LexStateNode frame) {
    final at = s.indexOf('-->');
    s.emit(TokenKind.comment, at < 0 ? s.length : at + 3);
    return at < 0 ? frame : frame.parent;
  }

  LexStateNode? _inFrontmatter(TokenScanner s, LexStateNode frame) {
    final next = s.embed(typescriptLanguage.lexer, frame, _endFrontmatter);
    if (identical(next, frame.parent) && s.startsWith('---')) {
      s.emitLength(TokenKind.punctuation, 3);
    }
    return next;
  }

  LexStateNode? _inRaw(
    TokenScanner s,
    LexStateNode frame,
    RawEmbedExit exit, {
    required bool isStyle,
  }) {
    final guest = isStyle
        ? (frame.flags == 1 ? scssLanguage.lexer : cssLanguage.lexer)
        : switch (frame.flags) {
            1 => typescriptLanguage.lexer,
            2 => tsxLanguage.lexer,
            _ => javascriptLanguage.lexer,
          };
    return s.embed(guest, frame, exit);
  }

  LexStateNode? _inExpr(
    TokenScanner s,
    LexStateNode frame, {
    required bool doubleClose,
  }) {
    final ended = s.embedBalanced(
      javascriptLanguage.lexer,
      _braces,
      balance: frame.flags,
      inner: s.states.idOf(frame.inner),
    );
    if (ended) {
      if (doubleClose && s.peek(1) == chCloseBrace) {
        s.emitLength(TokenKind.interpolation, 2);
      } else {
        s.emitLength(TokenKind.interpolation, 1);
      }
      return frame.parent;
    }
    return s.states.node(
      doubleClose ? _mustache : _expr,
      flags: s.embedBalance,
      parent: frame.parent,
      inner: s.states[s.embedGuest],
    );
  }

  LexStateNode? _markup(TokenScanner s) {
    final len = s.length;
    if (!isVue &&
        s.isFirstLine &&
        s.pos == 0 &&
        s.startsWith('---') &&
        s.skipBlanks(3) == len) {
      s.emitRest(TokenKind.punctuation);
      return s.states.node(_frontmatter);
    }
    while (!s.atEnd) {
      final c = s.current;
      if (c == chLess) {
        if (s.startsWith('<!--')) {
          s.emitLength(TokenKind.comment, 4);
          final at = s.indexOf('-->');
          s.emit(TokenKind.comment, at < 0 ? len : at + 3);
          if (at < 0) {
            return s.states.node(_comment);
          }
          continue;
        }
        final closing = s.peek(1) == chSlash;
        final nameStart = closing ? s.pos + 2 : s.pos + 1;
        if (nameStart < len && _isTagStart(s.unitAt(nameStart))) {
          s.emitLength(TokenKind.punctuation, closing ? 2 : 1);
          final nameEnd = _scanTagName(s, nameStart);
          var flags = closing ? _closingBit : 0;
          if (!closing) {
            if (_eqLower(s, nameStart, nameEnd, 'script')) {
              flags |= _scriptBit;
            } else if (_eqLower(s, nameStart, nameEnd, 'style')) {
              flags |= _styleBit;
            }
          }
          final first = s.unitAt(nameStart);
          final isComponent = first >= 0x41 && first <= 0x5A;
          s.emit(isComponent ? TokenKind.type : TokenKind.tag, nameEnd);
          return s.states.node(_tag, flags: flags);
        }
        s.emitLength(TokenKind.punctuation, 1);
      } else if (isVue && c == chOpenBrace && s.peek(1) == chOpenBrace) {
        s.emitLength(TokenKind.interpolation, 2);
        if (s.embedBalanced(javascriptLanguage.lexer, _braces)) {
          if (s.peek(1) == chCloseBrace) {
            s.emitLength(TokenKind.interpolation, 2);
          } else {
            s.emitLength(TokenKind.interpolation, 1);
          }
        } else {
          return s.states.node(
            _mustache,
            flags: s.embedBalance,
            inner: s.states[s.embedGuest],
          );
        }
      } else if (!isVue && c == chOpenBrace) {
        final next = s.peek(1);
        if (next == chHash ||
            next == chColon ||
            next == chAt ||
            // `{/if}`, not the `{/* comment */}` or `{// comment` forms.
            next == chSlash && isAlphaUnit(s.peek(2))) {
          final kwEnd = s.scanIdentifier(s.pos + 2);
          s
            ..emitLength(TokenKind.interpolation, 1)
            ..emit(TokenKind.keyword, kwEnd);
        } else {
          s.emitLength(TokenKind.interpolation, 1);
        }
        if (s.embedBalanced(javascriptLanguage.lexer, _braces)) {
          s.emitLength(TokenKind.interpolation, 1);
        } else {
          return s.states.node(
            _expr,
            flags: s.embedBalance,
            inner: s.states[s.embedGuest],
          );
        }
      } else {
        final stop = s.scanUntil2(chLess, chOpenBrace, s.pos + 1);
        s.emit(TokenKind.plain, stop);
      }
    }
    return null;
  }

  LexStateNode? _inTag(TokenScanner s, LexStateNode frame) {
    final len = s.length;
    var flags = frame.flags;
    while (!s.atEnd) {
      final c = s.current;
      if (isBlankUnit(c)) {
        s.emit(TokenKind.plain, s.skipBlanks());
      } else if (c == chGreater) {
        s.emitLength(TokenKind.punctuation, 1);
        if ((flags & _closingBit) == 0) {
          if ((flags & _scriptBit) != 0) {
            return s.states.node(
              _rawScript,
              flags: (flags & _tsxBit) != 0
                  ? 2
                  : ((flags & _tsBit) != 0 ? 1 : 0),
            );
          }
          if ((flags & _styleBit) != 0) {
            return s.states.node(
              _rawStyle,
              flags: (flags & _scssBit) != 0 ? 1 : 0,
            );
          }
        }
        return null;
      } else if (c == chSlash && s.peek(1) == chGreater) {
        s.emitLength(TokenKind.punctuation, 2);
        return null;
      } else if (c == chEquals) {
        s.emitLength(TokenKind.punctuation, 1);
        flags |= _pendingValBit;
      } else if (c == chDoubleQuote || c == chQuote) {
        final isLang =
            (flags & (_langAttrBit | _pendingValBit)) ==
            (_langAttrBit | _pendingValBit);
        final close = s.indexOfChar(c, s.pos + 1);
        if (close >= 0) {
          if (isLang) {
            flags |= _langBits(s, s.pos + 1, close);
          }
          s.emit(TokenKind.string, close + 1);
          flags &= ~(_langAttrBit | _pendingValBit);
        } else {
          if (isLang) {
            flags |= _langBits(s, s.pos + 1, len);
          }
          s.emitRest(TokenKind.string);
          return s.states.node(
            _quoted,
            flags: c,
            parent: s.states.node(
              _tag,
              flags: flags & ~(_langAttrBit | _pendingValBit),
            ),
          );
        }
      } else if (!isVue && c == chOpenBrace) {
        s.emitLength(TokenKind.interpolation, 1);
        if (s.embedBalanced(javascriptLanguage.lexer, _braces)) {
          s.emitLength(TokenKind.interpolation, 1);
          flags &= ~(_langAttrBit | _pendingValBit);
        } else {
          return s.states.node(
            _expr,
            flags: s.embedBalance,
            parent: s.states.node(
              _tag,
              flags: flags & ~(_langAttrBit | _pendingValBit),
            ),
            inner: s.states[s.embedGuest],
          );
        }
      } else if ((flags & _pendingValBit) != 0) {
        final start = s.pos;
        final end = _scanUnquoted(s, start);
        if (end == start) {
          s.emitLength(TokenKind.plain, 1);
        } else {
          if ((flags & _langAttrBit) != 0) {
            flags |= _langBits(s, start, end);
          }
          s.emit(TokenKind.string, end);
        }
        flags &= ~(_langAttrBit | _pendingValBit);
      } else if (_isAttrStart(c)) {
        final start = s.pos;
        final end = _scanAttr(s, start);
        final isDirective =
            c == chAt ||
            c == chColon ||
            c == chHash ||
            s.startsWithAt('v-', start) ||
            s.startsWithAt('bind:', start) ||
            s.startsWithAt('on:', start) ||
            s.startsWithAt('class:', start);
        final isLang = _eqLower(s, start, end, 'lang');
        flags = isLang ? (flags | _langAttrBit) : (flags & ~_langAttrBit);
        s.emit(isDirective ? TokenKind.keyword : TokenKind.attribute, end);
      } else {
        s.emitLength(TokenKind.plain, 1);
      }
    }
    return flags == frame.flags ? frame : s.states.node(_tag, flags: flags);
  }

  LexStateNode? _inQuoted(TokenScanner s, LexStateNode frame) {
    final close = s.indexOfChar(frame.flags);
    s.emit(TokenKind.string, close < 0 ? s.length : close + 1);
    return close < 0 ? frame : frame.parent;
  }
}

final class _FrontmatterExit extends RawEmbedExit {
  const _FrontmatterExit();

  @override
  int findExit(TokenScanner s, int from, int limit, LexStateNode hostFrame) {
    if (from == 0 && s.startsWith('---') && s.skipBlanks(3) == limit) {
      return 0;
    }
    return limit;
  }
}

final class _TagExit extends RawEmbedExit {
  const _TagExit(this.name);

  final String name;

  @override
  int findExit(TokenScanner s, int from, int limit, LexStateNode hostFrame) {
    var i = from;
    while (true) {
      i = s.indexFrom('</', i);
      if (i < 0 || i >= limit) {
        return limit;
      }
      final end = i + 2 + name.length;
      if (end <= limit && _eqLower(s, i + 2, end, name)) {
        if (end == s.length || !_isTagPart(s.unitAt(end))) {
          return i;
        }
      }
      i += 2;
    }
  }
}

/// Tag flags for the value `[from, to)` of a `lang` attribute.
int _langBits(TokenScanner s, int from, int to) {
  if (_eqLower(s, from, to, 'ts') || _eqLower(s, from, to, 'typescript')) {
    return _tsBit;
  }
  if (_eqLower(s, from, to, 'tsx')) {
    return _tsxBit;
  }
  return _eqLower(s, from, to, 'scss') || _eqLower(s, from, to, 'less')
      ? _scssBit
      : 0;
}

bool _eqLower(TokenScanner s, int from, int to, String lower) =>
    to - from == lower.length && s.hasLowerAt(lower, from);

bool _isTagStart(int u) => isAlphaUnit(u) || u == 0x5F;

bool _isTagPart(int u) =>
    isAlphaUnit(u) || isDigitUnit(u) || u == 0x5F || u == 0x2D || u == 0x2E;

bool _isAttrStart(int u) =>
    isAlphaUnit(u) ||
    u == 0x5F ||
    u == chAt ||
    u == chColon ||
    u == chHash ||
    u == 0x2E;

int _scanTagName(TokenScanner s, int from) {
  final len = s.length;
  var i = from;
  while (i < len && _isTagPart(s.unitAt(i))) {
    i++;
  }
  return i;
}

int _scanAttr(TokenScanner s, int from) {
  final len = s.length;
  var i = from;
  while (i < len) {
    final u = s.unitAt(i);
    if (isBlankUnit(u) ||
        u == chEquals ||
        u == chGreater ||
        u == chSlash ||
        u == chDoubleQuote ||
        u == chQuote) {
      break;
    }
    i++;
  }
  return i;
}

int _scanUnquoted(TokenScanner s, int from) {
  final len = s.length;
  var i = from;
  while (i < len) {
    final u = s.unitAt(i);
    if (isBlankUnit(u) || u == chGreater || u == chLess || u == chDoubleQuote) {
      break;
    }
    i++;
  }
  return i;
}
