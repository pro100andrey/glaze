/// HTTP request and response file language definition and lexer.
library;

import '../kernel/ascii.dart';
import '../kernel/char_table.dart';
import '../kernel/editing.dart';
import '../kernel/language.dart';
import '../kernel/scanner.dart';
import '../kernel/state_table.dart';
import '../kernel/token.dart';
import '../kernel/word_table.dart';
import 'graphql.dart';
import 'html.dart';
import 'json.dart';

/// HTTP / REST client files (`.http`, `.rest`): `###` request separators,
/// `#`/`//` comments, `@var = value` variables, `{{var}}` interpolations,
/// request/status lines, `Header: value` pairs, and embedded JSON, HTML/XML,
/// or GraphQL request/response bodies.
const httpLanguage = Language(
  name: 'http',
  aliases: ['rest', 'restclient'],
  extensions: ['http', 'rest'],
  editing: EditingData(
    lineComment: '#',
    quotes: '"',
  ),
  lexer: _HttpLexer(),
);

const _headers = 1; // flags: body kind
const _body = 2; // flags: body kind

const _bodyJson = 1;
const _bodyHtml = 2;
const _bodyGraphql = 3;

const _endRequest = _RequestExit();

final _methods = WordSet.split(
  'GET POST PUT DELETE PATCH HEAD OPTIONS CONNECT TRACE',
);

final class _HttpLexer extends Lexer {
  const _HttpLexer();

  @override
  StateId skipLine(TokenScanner s, StateId state) {
    if (state.isRoot && !s.isBalancedGuest) {
      final first = s.skipBlanks(0);
      if (first == s.length) {
        return StateId.root;
      }
      final c = s.unitAt(first);
      if (c == chHash ||
          c == chAt ||
          (c == chSlash && s.unitAt(first + 1) == chSlash)) {
        return StateId.root;
      }
    }
    return lexLine(s, state);
  }

  @override
  StateId lexLine(TokenScanner s, StateId state) {
    final frame = s.states[state];
    final next = switch (frame?.mode) {
      _headers => _headerLine(s, frame!),
      _body => _bodyLine(s, frame!),
      _ => _headLine(s),
    };
    return s.states.idOf(next);
  }

  LexStateNode? _headLine(TokenScanner s) {
    final len = s.length;
    if (s.startsWith('###')) {
      s.emitRest(TokenKind.heading);
      return null;
    }
    final first = s.skipBlanks(0);
    if (first == len) {
      s.emitRest(TokenKind.plain);
      return null;
    }
    final c = s.unitAt(first);
    if (c == chHash || (c == chSlash && s.unitAt(first + 1) == chSlash)) {
      s.emitRest(TokenKind.comment);
      return null;
    }
    if (c == chAt && isIdentStartUnit(s.unitAt(first + 1))) {
      s
        ..emit(TokenKind.plain, first)
        ..emit(TokenKind.variable, s.scanIdentifier(first + 1));
      final eq = s.skipBlanks();
      if (eq < len && s.unitAt(eq) == chEquals) {
        s
          ..emit(TokenKind.plain, eq)
          ..emitLength(TokenKind.operator, 1);
      }
      _emitWithTemplates(s, TokenKind.string);
      return null;
    }
    if (s.startsWithAt('HTTP/', first)) {
      final verEnd = _scanNonBlank(s, first);
      s
        ..emit(TokenKind.plain, first)
        ..emit(TokenKind.constant, verEnd);
      final codeStart = s.skipBlanks();
      if (codeStart < len && isDigitUnit(s.unitAt(codeStart))) {
        final codeEnd = _scanNonBlank(s, codeStart);
        s
          ..emit(TokenKind.plain, codeStart)
          ..emit(TokenKind.number, codeEnd);
      }
      s.emitRest(TokenKind.string);
      return s.states.node(_headers);
    }
    if (s.hasLowerAt('http://', first) || s.hasLowerAt('https://', first)) {
      s.emit(TokenKind.plain, first);
      _requestTarget(s);
      return s.states.node(_headers);
    }
    final wordEnd = s.scanIdentifier(first);
    if (wordEnd > first &&
        s.hasWord(_methods, first, wordEnd) &&
        (wordEnd == len || isBlankUnit(s.unitAt(wordEnd)))) {
      s
        ..emit(TokenKind.plain, first)
        ..emit(TokenKind.keyword, wordEnd);
      final urlStart = s.skipBlanks();
      s.emit(TokenKind.plain, urlStart);
      _requestTarget(s);
      return s.states.node(_headers);
    }
    _emitWithTemplates(s, TokenKind.plain);
    return null;
  }

  /// Emits the URL at [TokenScanner.pos] and an optional `HTTP/x` version.
  static void _requestTarget(TokenScanner s) {
    final urlEnd = _scanNonBlank(s, s.pos);
    _emitSliceWithTemplates(s, urlEnd, TokenKind.string);
    final verStart = s.skipBlanks();
    if (verStart < s.length && s.startsWithAt('HTTP/', verStart)) {
      s
        ..emit(TokenKind.plain, verStart)
        ..emitRest(TokenKind.constant);
    } else {
      _emitWithTemplates(s, TokenKind.plain);
    }
  }

  LexStateNode? _headerLine(TokenScanner s, LexStateNode frame) {
    final len = s.length;
    if (s.startsWith('###')) {
      s.emitRest(TokenKind.heading);
      return null;
    }
    final first = s.skipBlanks(0);
    if (first == len) {
      s.emitRest(TokenKind.plain);
      return s.states.node(_body, flags: frame.flags);
    }
    final c = s.unitAt(first);
    if (c == chHash || (c == chSlash && s.unitAt(first + 1) == chSlash)) {
      s.emitRest(TokenKind.comment);
      return frame;
    }
    final colon = s.indexOfChar(chColon, first);
    if (colon > first) {
      final isContentType = _eqLower(s, first, colon, 'content-type');
      s
        ..emit(TokenKind.plain, first)
        ..emit(TokenKind.key, colon)
        ..emitLength(TokenKind.punctuation, 1);
      final valStart = s.skipBlanks();
      s.emit(TokenKind.plain, valStart);
      var kind = frame.flags;
      if (isContentType) {
        if (_containsLower(s, valStart, len, 'json')) {
          kind = _bodyJson;
        } else if (_containsLower(s, valStart, len, 'xml') ||
            _containsLower(s, valStart, len, 'html')) {
          kind = _bodyHtml;
        } else if (_containsLower(s, valStart, len, 'graphql')) {
          kind = _bodyGraphql;
        }
      }
      _emitWithTemplates(s, TokenKind.string);
      return kind == frame.flags ? frame : s.states.node(_headers, flags: kind);
    }
    _emitWithTemplates(s, TokenKind.plain);
    return frame;
  }

  LexStateNode? _bodyLine(TokenScanner s, LexStateNode frame) {
    if (s.startsWith('###')) {
      s.emitRest(TokenKind.heading);
      return null;
    }
    final guest = switch (frame.flags) {
      _bodyJson => jsonLanguage.lexer,
      _bodyHtml => htmlLanguage.lexer,
      _bodyGraphql => graphqlLanguage.lexer,
      _ => null,
    };
    if (guest != null) {
      final next = s.embed(guest, frame, _endRequest);
      if (identical(next, frame.parent) && s.startsWith('###')) {
        s.emitRest(TokenKind.heading);
        return null;
      }
      return next;
    }
    _emitWithTemplates(s, TokenKind.plain);
    return frame;
  }
}

final class _RequestExit extends RawEmbedExit {
  const _RequestExit();

  @override
  int findExit(TokenScanner s, int from, int limit, LexStateNode hostFrame) {
    if (from == 0 && s.startsWith('###')) {
      return 0;
    }
    return limit;
  }
}

void _emitWithTemplates(TokenScanner s, TokenKind base) =>
    _emitSliceWithTemplates(s, s.length, base);

void _emitSliceWithTemplates(TokenScanner s, int limit, TokenKind base) {
  while (s.pos < limit) {
    final open = s.indexFrom('{{', s.pos);
    if (open < 0 || open >= limit) {
      s.emit(base, limit);
      return;
    }
    s.emit(base, open);
    final close = s.indexFrom('}}', open + 2);
    if (close < 0 || close + 2 > limit) {
      s.emit(base, limit);
      return;
    }
    s.emit(TokenKind.interpolation, close + 2);
  }
}

int _scanNonBlank(TokenScanner s, int from) {
  final len = s.length;
  var i = from;
  while (i < len && !isBlankUnit(s.unitAt(i))) {
    i++;
  }
  return i;
}

bool _eqLower(TokenScanner s, int from, int to, String lower) =>
    to - from == lower.length && s.hasLowerAt(lower, from);

bool _containsLower(TokenScanner s, int from, int to, String needle) {
  final max = to - needle.length;
  for (var i = from; i <= max; i++) {
    if (s.hasLowerAt(needle, i)) {
      return true;
    }
  }
  return false;
}
