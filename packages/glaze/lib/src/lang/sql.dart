/// SQL language definition and lexer.
library;

import 'dart:typed_data';

import '../kernel/ascii.dart';
import '../kernel/char_table.dart';
import '../kernel/editing.dart';
import '../kernel/language.dart';
import '../kernel/scanner.dart';
import '../kernel/state_table.dart';
import '../kernel/token.dart';
import '../kernel/word_table.dart';

/// SQL across PostgreSQL, MySQL, SQLite, and SQL Server dialects:
/// case-insensitive keywords/types/literals via one caseless [WordTable],
/// zero-substring `key` disambiguation, doubled-quote strings, `E'...'`
/// escapes, `$$...$$` / `$tag$...$tag$` dollar-quoted strings, nested block
/// comments, placeholders, and `::` casts.
const sqlLanguage = Language(
  name: 'sql',
  aliases: [
    'psql',
    'pgsql',
    'postgresql',
    'postgres',
    'mysql',
    'sqlite',
    'tsql',
    'plsql',
  ],
  extensions: ['sql', 'psql', 'pgsql'],
  editing: EditingData(
    lineComment: '--',
    blockComment: (open: '/*', close: '*/'),
    quotes: '"\'`',
  ),
  lexer: _SqlLexer(),
);

const _comment = 0; // flags: nesting depth above the bits of the table before
const _string = 1; // flags: 1 when backslash escapes enabled
const _dollarQuoted = 2; // text: closing `$tag$`
const _tableNext = 3; // a table name follows; flags: 1 in the list of `FROM`

const _inTableList = 1;
const _beforeTable = 2;
const _depthShift = 2;

const _kwBit = 1;
const _typeBit = 2;
const _litBit = 4;
const _fnBit = 8;
const _keyBit = 16;
const _tableBit = 32; // a table or procedure name follows

final _words = WordTable.combine(
  const [
    (
      [
        'add', 'alter', 'analyze', 'and', 'any', 'as', 'asc', //
        'auto_increment', 'autoincrement', 'begin', 'between', 'by', 'cascade',
        'case', 'cast', 'check', 'collate', 'column', 'commit', 'conflict',
        'constraint', 'copy', 'create', 'cross', 'cube', 'current_date',
        'current_time', 'current_timestamp', 'current_user', 'database',
        'declare', 'default', 'delete', 'desc', 'distinct', 'do', 'drop',
        'else', 'elseif', 'elsif', 'end', 'escape', 'except', 'exception',
        'exec', 'execute', 'exists', 'explain', 'fetch', 'filter', 'first',
        'following', 'for', 'foreign', 'from', 'full', 'function', 'generated',
        'grant', 'group', 'grouping', 'having', 'identity', 'if', 'ilike',
        'in', 'index', 'inner', 'insert', 'intersect', 'into', 'is', 'isnull',
        'join', 'key', 'language', 'last', 'lateral', 'left', 'like', 'limit',
        'lock', 'loop', 'materialized', 'matched', 'merge', 'natural', 'next',
        'not', 'nothing', 'notnull', 'nulls', 'of', 'offset', 'on', 'only',
        'or', 'order', 'outer', 'over', 'partition', 'pragma', 'precision',
        'preceding', 'primary', 'procedure', 'raise', 'range', 'recursive',
        'references', 'release', 'rename', 'replace', 'restrict', 'return',
        'returning', 'returns', 'revoke', 'right', 'rollback', 'row', 'rows',
        'savepoint', 'schema', 'select', 'sequence', 'set', 'show', 'some',
        'stored', 'table', 'tablesample', 'temp', 'temporary', 'then', 'to',
        'top', 'transaction', 'trigger', 'truncate', 'unbounded', 'union',
        'unique', 'unsigned', 'update', 'use', 'using', 'vacuum', 'values',
        'varying', 'view', 'virtual', 'when', 'where', 'while', 'window',
        'with', 'without', 'work', 'zone',
      ],
      _kwBit,
    ),
    (
      [
        'array', 'bigint', 'bigserial', 'binary', 'bit', 'blob', 'bool', //
        'boolean', 'bytea', 'char', 'character', 'cidr', 'citext', 'clob',
        'date', 'datetime', 'datetime2', 'decimal', 'double', 'enum', 'float',
        'float4', 'float8', 'geometry', 'inet', 'int', 'int2', 'int4', 'int8',
        'integer', 'interval', 'json', 'jsonb', 'longtext', 'macaddr',
        'mediumint', 'mediumtext', 'money', 'nchar', 'number', 'numeric',
        'nvarchar', 'nvarchar2', 'oid', 'real', 'serial', 'smalldatetime',
        'smallint', 'smallserial', 'text', 'time', 'timestamp', 'timestamptz',
        'timetz', 'tinyint', 'tsvector', 'uuid', 'varbinary', 'varchar',
        'varchar2', 'xml',
      ],
      _typeBit,
    ),
    (['true', 'false', 'null'], _litBit),
    (['left', 'replace', 'right'], _fnBit),
    (['key'], _keyBit),
    (
      [
        'delete', 'exec', 'execute', 'exists', 'from', 'identity_insert', //
        'insert', 'into', 'join', 'merge', 'on', 'proc', 'procedure', 'table',
        'update', 'using',
      ],
      _tableBit,
    ),
  ],
  caseless: true,
);

/// Units that keep a line off the fast path of `skipLine`: `'`, `/`, `$`, `#`,
/// and `-`.
final Uint8List _mayMatter = () {
  final table = Uint8List(128);
  for (final unit in const [0x27, 0x2F, 0x24, 0x23, 0x2D]) {
    table[unit] = 1;
  }
  return table;
}();

/// Whether the line may end where a table name follows: after a keyword such as
/// `JOIN` or after a comma in the list of `FROM`.
bool _mayEndBeforeTable(TokenScanner s) {
  var end = s.length;
  while (end > 0 && isBlankUnit(s.unitAt(end - 1))) {
    end--;
  }
  if (s.unitAt(end - 1) == chComma) {
    for (var i = end - 5; i >= 0; i--) {
      if (foldAscii(s.unitAt(i)) == 0x66 && s.hasLowerAt('from', i)) {
        return true;
      }
    }
    return false;
  }
  var from = end;
  while (from > 0 && isIdentPartUnit(s.unitAt(from - 1))) {
    from--;
  }
  // The keyword may touch a number: `1FROM`, `0xBJOIN`.
  return end > from &&
      (isDigitUnit(s.unitAt(from)) ||
          (s.lookupRange(_words, from, end) & _tableBit) != 0);
}

final class _SqlLexer extends Lexer {
  const _SqlLexer();

  @override
  StateId skipLine(TokenScanner s, StateId state) {
    if (state.isRoot &&
        !s.isBalancedGuest &&
        s.scanOutsideTable(_mayMatter) == s.length &&
        !_mayEndBeforeTable(s)) {
      return StateId.root;
    }
    return lexLine(s, state);
  }

  @override
  StateId lexLine(TokenScanner s, StateId state) {
    final frame = s.states[state];
    final pooled = s.lexerScratch;
    final _Line line;
    if (pooled is _Line) {
      s.lexerScratch = null;
      line = pooled..reset(s);
    } else {
      line = _Line(s);
    }
    LexStateNode? result;
    if (frame != null && frame.mode == _tableNext) {
      line
        .._tableFollows = true
        .._tableList = frame.flags != 0;
      result = line.code();
    } else if (frame != null) {
      final open = switch (frame.mode) {
        _comment => line.commentRest(frame),
        _string => line.stringRest(frame),
        _ => line.dollarRest(frame),
      };
      result = open ?? line.code();
    } else {
      result = line.code();
    }
    s.lexerScratch = line;
    return s.states.idOf(result);
  }
}

final class _Line {
  _Line(this.s);

  TokenScanner s;
  var value = false;
  var _noBracketClose = false;

  // Whether only blanks and comments follow the last `FROM` or the like, or
  // the last comma of its list.
  var _tableFollows = false;

  // Whether a comma leads to another table, as after `FROM #a x`.
  var _tableList = false;

  // Whether `\'` escapes on this line: `null` until a string needs to know.
  bool? _backslashQuotes;

  void reset(TokenScanner scanner) {
    s = scanner;
    value = false;
    _noBracketClose = false;
    _tableFollows = false;
    _tableList = false;
    _backslashQuotes = null;
  }

  LexStateNode? commentRest(LexStateNode frame) {
    final flags = frame.flags;
    final depth = _commentFrom(s.pos, flags >> _depthShift);
    if (depth > 0) {
      return frame.withFlags(depth << _depthShift | flags & 3);
    }
    _tableFollows = flags & _beforeTable != 0;
    _tableList = flags & _inTableList != 0;
    return null;
  }

  int _commentFrom(int from, int depth) {
    var d = depth;
    var i = from;
    final len = s.length;
    while (i < len && d > 0) {
      final c = s.unitAt(i);
      if (c == chStar && i + 1 < len && s.unitAt(i + 1) == chSlash) {
        d--;
        i += 2;
      } else if (c == chSlash && i + 1 < len && s.unitAt(i + 1) == chStar) {
        d++;
        i += 2;
      } else {
        i++;
      }
    }
    s.emit(TokenKind.comment, i);
    return d;
  }

  LexStateNode? stringRest(LexStateNode frame) {
    if (_stringFrom(s.pos, escapes: frame.flags == 1)) {
      value = true;
      return null;
    }
    return frame;
  }

  LexStateNode? dollarRest(LexStateNode frame) {
    final close = s.indexOf(frame.text);
    s.emit(TokenKind.string, close < 0 ? s.length : close + frame.text.length);
    if (close < 0) {
      return frame;
    }
    value = true;
    return null;
  }

  LexStateNode? code() {
    while (!s.atEnd) {
      final c = s.current;
      final next = s.peek(1);
      if (isBlankUnit(c)) {
        s.emit(TokenKind.plain, s.skipBlanks());
        continue;
      }
      final tableHere = _tableFollows;
      _tableFollows = false;
      if (isIdentStartUnit(c)) {
        final frame = _name();
        if (frame != null) {
          return frame;
        }
      } else if (isDigitUnit(c) || c == chDot && isDigitUnit(next) && !value) {
        _number();
        value = true;
      } else if (c == chQuote) {
        if (!_stringFrom(s.pos + 1, escapes: false)) {
          return s.states.node(_string);
        }
        value = true;
      } else if (c == chDoubleQuote || c == chBacktick) {
        _quotedName(c);
      } else if (c == chOpenBracket) {
        _bracket();
      } else if (c == chMinus && next == chMinus ||
          c == chHash && _hashComment(tableHere: tableHere)) {
        s.emitRest(TokenKind.comment);
        _tableFollows = tableHere;
      } else if (c == chSlash && next == chStar) {
        final depth = _commentFrom(s.pos + 2, 1);
        if (depth > 0) {
          return s.states.node(
            _comment,
            flags:
                depth << _depthShift |
                (tableHere ? _beforeTable : 0) |
                (_tableList ? _inTableList : 0),
          );
        }
        _tableFollows = tableHere;
      } else if (c == chDollar) {
        final frame = _dollarAt();
        if (frame != null) {
          return frame;
        }
      } else if (c == chColon) {
        _colonAt();
      } else if (c == chAt) {
        _atSign();
      } else if (c == chQuestion) {
        if (next == chBar || next == chAmp) {
          s.emitLength(TokenKind.punctuation, 1);
          value = false;
        } else {
          s.emitLength(TokenKind.variable, 1);
          value = true;
        }
      } else if (c == chCloseParen || c == chCloseBracket) {
        s.emitLength(TokenKind.plain, 1);
        value = true;
        if (c == chCloseParen) {
          _tableList = false; // `EXTRACT(YEAR FROM d)`
        }
      } else if (_isOperator(c)) {
        s.emitLength(TokenKind.punctuation, 1);
        value = false;
      } else {
        s.emitLength(TokenKind.plain, 1);
        value = false;
        if (c == chComma) {
          _tableFollows = _tableList;
        } else if (c == chSemicolon) {
          _tableList = false;
        }
      }
    }
    return _tableFollows
        ? s.states.node(_tableNext, flags: _tableList ? 1 : 0)
        : null;
  }

  static bool _isOperator(int c) => switch (c) {
    0x3D || 0x2B || 0x2D || 0x2A || 0x2F || 0x25 || 0x3C || 0x3E => true,
    0x21 || 0x26 || 0x7C || 0x5E || 0x7E || 0x3F || 0x3A => true,
    _ => false,
  };

  LexStateNode? _name() {
    final start = s.pos;
    final end = s.scanWord(allowDollar: true);
    final length = end - start;
    final after = end < s.length ? s.unitAt(end) : -1;
    if (after == chQuote && length == 1) {
      final p = foldAscii(s.unitAt(start));
      if (p == 0x65 || p == 0x6E || p == 0x62 || p == 0x78) {
        s.emit(TokenKind.string, end + 1);
        return _prefixed(p == 0x65);
      }
    }
    if (length == 1 &&
        foldAscii(s.unitAt(start)) == 0x75 &&
        after == chAmp &&
        end + 1 < s.length &&
        s.unitAt(end + 1) == chQuote) {
      s.emit(TokenKind.string, end + 2);
      return _prefixed(false);
    }
    value = true;
    if (start > 0 && s.unitAt(start - 1) == chDot) {
      s.emit(TokenKind.plain, end);
      return null;
    }
    if (length < 2 || length > 17) {
      s.emit(TokenKind.plain, end);
      return null;
    }
    final tag = s.lookupLastWord(_words, start, end);
    if ((tag & _kwBit) != 0) {
      if ((after == chOpenParen && (tag & _fnBit) != 0) ||
          ((tag & _keyBit) != 0 && !_keyIsKeyword(start))) {
        s.emit(TokenKind.plain, end);
        return null;
      }
      s.emit(TokenKind.keyword, end);
      value = false;
      if (length == 4 && s.hasLowerAt('from', start)) {
        _tableList = true;
      } else if (length != 2 || !s.hasLowerAt('as', start)) {
        _tableList = false;
      }
    } else if ((tag & _typeBit) != 0) {
      s.emit(TokenKind.type, end);
    } else if ((tag & _litBit) != 0) {
      s.emit(TokenKind.constant, end);
    } else {
      s.emit(TokenKind.plain, end);
    }
    _tableFollows = (tag & _tableBit) != 0;
    return null;
  }

  LexStateNode? _prefixed(bool escapes) {
    if (_stringFrom(s.pos, escapes: escapes)) {
      value = true;
      return null;
    }
    return s.states.node(_string, flags: escapes ? 1 : 0);
  }

  /// Zero-substring check verifying `key` is preceded by `primary`, `foreign`,
  /// or `unique`.
  bool _keyIsKeyword(int start) {
    var j = start - 1;
    if (j < 0 || !isBlankUnit(s.unitAt(j))) {
      return false;
    }
    while (j >= 0 && isBlankUnit(s.unitAt(j))) {
      j--;
    }
    final end = j + 1;
    while (j >= 0 && isAlphaUnit(s.unitAt(j))) {
      j--;
    }
    final from = j + 1;
    final len = end - from;
    return (len == 7 && s.hasLowerAt('primary', from)) ||
        (len == 7 && s.hasLowerAt('foreign', from)) ||
        (len == 6 && s.hasLowerAt('unique', from));
  }

  void _number() {
    var i = s.pos;
    final radix = s.unitAt(i) == 0x30 ? foldAscii(s.unitAt(i + 1)) : 0;
    if ((radix == 0x78 || radix == 0x62) && isHexUnit(s.unitAt(i + 2))) {
      i = s.scanFlags(charHex | charDigitSep, i + 2);
    } else {
      i = _digits(i);
      if (s.unitAt(i) == chDot) {
        final next = s.unitAt(i + 1);
        if (isDigitUnit(next) || !isIdentPartUnit(next) && next != chDot) {
          i = _digits(i + 1);
        }
      }
      if (foldAscii(s.unitAt(i)) == 0x65) {
        final sign = s.unitAt(i + 1) == chPlus || s.unitAt(i + 1) == chMinus
            ? 1
            : 0;
        if (isDigitUnit(s.unitAt(i + 1 + sign))) {
          i = _digits(i + 1 + sign);
        }
      }
    }
    s.emit(TokenKind.number, i);
  }

  int _digits(int from) {
    final len = s.length;
    var i = from;
    while (i < len) {
      final c = s.unitAt(i);
      if (!isDigitUnit(c) &&
          !(c == chUnderscore && i + 1 < len && isDigitUnit(s.unitAt(i + 1)))) {
        return i;
      }
      i++;
    }
    return i;
  }

  /// Whether only a comma precedes [TokenScanner.pos] on the line, as in a list
  /// that goes on from the line before.
  bool _afterLeadingComma() {
    var i = s.pos;
    while (i > 0 && isBlankUnit(s.unitAt(i - 1))) {
      i--;
    }
    return i > 0 && s.unitAt(i - 1) == chComma && s.skipBlanks(0) == i - 1;
  }

  /// Whether the `#` at [TokenScanner.pos] starts a MySQL comment rather
  /// than PostgreSQL's `#>`, `#>>`, `#-` or `#` operator, or a `#temp` name.
  bool _hashComment({required bool tableHere}) {
    final before = s.peek(-1);
    if (before >= 0 && !isBlankUnit(before) && !_endsToken(before)) {
      return false;
    }
    final next = s.peek(1);
    if (next == chGreater || next == chMinus) {
      return false;
    }
    if ((isIdentStartUnit(next) || next == chHash) &&
        (_namesTable(tableHere: tableHere) || _afterLeadingComma())) {
      return false;
    }
    if (!value) {
      return true;
    }
    // An operator only when an operand clearly follows.
    var i = s.skipBlanks(s.pos + 1);
    final u = s.unitAt(i);
    if (u == chOpenParen || u == chDollar || u == chAt || u == chColon) {
      return false;
    }
    if (!isIdentPartUnit(u)) {
      return true;
    }
    i = s.scanIdentifier(i);
    if (s.unitAt(i) == chQuote) {
      // `B'1010'`, not `it's`.
      final p = foldAscii(s.unitAt(i - 1));
      return !((p == 0x62 || p == 0x78) && isBlankUnit(s.unitAt(i - 2)));
    }
    i = s.skipBlanks(i);
    final after = s.unitAt(i);
    if (after == chSemicolon ||
        after == chComma ||
        after == chCloseParen ||
        after == chColon && s.unitAt(i + 1) == chColon ||
        _goesOn(after)) {
      return false;
    }
    // `a # b FROM t`, but not `a # total from last year`.
    final word = s.scanIdentifier(i);
    return !(s.isWord(i, word, 'FROM') ||
        s.isWord(i, word, 'AS') ||
        s.isWord(i, word, 'WHERE') ||
        s.isWord(i, word, 'AND') ||
        s.isWord(i, word, 'OR'));
  }

  /// Whether the `#name` or `##name` at [TokenScanner.pos] is a temporary table
  /// of SQL Server.
  bool _namesTable({required bool tableHere}) {
    var from = s.pos + 1;
    if (s.unitAt(from) == chHash) {
      from++;
    }
    if (!isIdentStartUnit(s.unitAt(from))) {
      return false;
    }
    final to = s.scanIdentifier(from);
    if (s.unitAt(to) == chDot && _startsColumn(s.unitAt(to + 1))) {
      return true;
    }
    if (tableHere) {
      return true;
    }
    var end = s.pos;
    while (end > 0 && isBlankUnit(s.unitAt(end - 1))) {
      end--;
    }
    if (s.unitAt(end - 1) != chComma) {
      return false;
    }
    // The list may have begun on an earlier line: `a, #b`, but not
    // `id INT, #the key`.
    final next = s.skipBlanks(to);
    final after = s.unitAt(next);
    return next >= s.length ||
        after == chComma ||
        after == chSemicolon ||
        after == chCloseParen ||
        s.scanIdentifier(next) == next + 5 && s.hasLowerAt('where', next);
  }

  /// Whether [unit] after `a # b` goes on with an expression rather than prose.
  static bool _goesOn(int unit) =>
      unit == chEquals ||
      unit == chLess ||
      unit == chGreater ||
      unit == chPlus ||
      unit == chStar ||
      unit == chPercent ||
      unit == chBar ||
      unit == chAmp ||
      unit == chBang ||
      unit == chCaret ||
      unit == chHash;

  /// Whether a comment may touch [unit], unlike the `#` of `serial#`.
  static bool _endsToken(int unit) =>
      unit == chSemicolon ||
      unit == chComma ||
      unit == chOpenParen ||
      unit == chCloseParen ||
      unit == chCloseBracket ||
      unit == chQuote ||
      unit == chDoubleQuote ||
      unit == chBacktick;

  static bool _startsColumn(int unit) =>
      isIdentStartUnit(unit) ||
      unit == chStar ||
      unit == chOpenBracket ||
      unit == chDoubleQuote;

  /// Whether the line, read from inside a string at [from], ends inside a
  /// string when `\` does or does not escape.
  bool _endsInString(int from, {required bool backslash}) {
    final len = s.length;
    var open = true;
    var i = from;
    while (i < len) {
      final c = s.unitAt(i);
      if (open) {
        if (backslash && c == chBackslash) {
          i++;
        } else if (c == chQuote) {
          open = false;
        }
      } else if (c == chQuote) {
        open = true;
      } else if (c == chMinus && s.unitAt(i + 1) == chMinus || c == chHash) {
        break;
      } else if (c == chSlash && s.unitAt(i + 1) == chStar) {
        final close = s.indexFrom('*/', i + 2);
        if (close < 0) {
          break;
        }
        i = close + 1;
      } else if (c == chDoubleQuote || c == chBacktick) {
        final close = s.indexOfChar(c, i + 1);
        if (close < 0) {
          break;
        }
        i = close;
      }
      i++;
    }
    return open;
  }

  bool _stringFrom(int from, {required bool escapes}) {
    final len = s.length;
    var mysql = false;
    if (!escapes) {
      // Decided once, so the line is searched for `\\` only once.
      mysql = _backslashQuotes ??=
          s.indexOfChar(chBackslash, from) >= 0 &&
          _endsInString(from, backslash: false) &&
          !_endsInString(from, backslash: true);
    }
    var i = from;
    while (i < len) {
      final c = s.unitAt(i);
      if (c == chQuote) {
        if (i + 1 < len && s.unitAt(i + 1) == chQuote) {
          s
            ..emit(TokenKind.string, i)
            ..emit(TokenKind.escape, i + 2);
          i += 2;
          continue;
        }
        s.emit(TokenKind.string, i + 1);
        return true;
      }
      if (c == chBackslash && (escapes || mysql)) {
        s.emit(TokenKind.string, i);
        i = _escapeEnd(i + 1);
        s.emit(TokenKind.escape, i);
      } else {
        i++;
      }
    }
    s.emit(TokenKind.string, len);
    return false;
  }

  int _escapeEnd(int at) {
    final len = s.length;
    final c = s.unitAt(at);
    final digits = c == 0x78
        ? 2
        : c == 0x75
        ? 4
        : c == 0x55
        ? 8
        : 0;
    if (digits > 0) {
      var i = at + 1;
      for (var n = 0; n < digits && i < len && isHexUnit(s.unitAt(i)); n++) {
        i++;
      }
      return i;
    }
    if (isOctalUnit(c)) {
      var i = at;
      for (var n = 0; n < 3 && i < len && isOctalUnit(s.unitAt(i)); n++) {
        i++;
      }
      return i;
    }
    return c == -1 ? at : s.characterEnd(at);
  }

  void _quotedName(int quote) {
    final len = s.length;
    var i = s.pos + 1;
    while (i < len) {
      final c = s.unitAt(i);
      i++;
      if (c == quote) {
        if (i >= len || s.unitAt(i) != quote) {
          break;
        }
        i++;
      }
    }
    s.emit(TokenKind.plain, i);
    value = true;
  }

  void _bracket() {
    final len = s.length;
    if (!value &&
        !_noBracketClose &&
        s.pos + 1 < len &&
        isIdentStartUnit(s.unitAt(s.pos + 1))) {
      var j = s.pos + 1;
      while (j < len) {
        if (s.unitAt(j) == chCloseBracket) {
          if (j + 1 < len && s.unitAt(j + 1) == chCloseBracket) {
            j += 2;
            continue;
          }
          s.emit(TokenKind.plain, j + 1);
          value = true;
          return;
        }
        j++;
      }
      _noBracketClose = true;
    }
    s.emitLength(TokenKind.plain, 1);
    value = false;
  }

  LexStateNode? _dollarAt() {
    final start = s.pos;
    if (isDigitUnit(s.peek(1))) {
      s.emit(TokenKind.variable, s.scanFlags(charDigit, start + 1));
      value = true;
      return null;
    }
    var j = start + 1;
    if (j < s.length && isIdentStartUnit(s.unitAt(j))) {
      j = s.scanIdentifier(j);
    }
    if (j < s.length && s.unitAt(j) == chDollar) {
      final tag = s.substring(start, j + 1);
      final close = s.indexFrom(tag, j + 1);
      value = true;
      if (close < 0) {
        s.emitRest(TokenKind.string);
        return s.states.node(_dollarQuoted, text: tag);
      }
      s.emit(TokenKind.string, close + tag.length);
      return null;
    }
    s.emitLength(TokenKind.plain, 1);
    value = false;
    return null;
  }

  void _colonAt() {
    if (s.peek(1) == chColon) {
      s.emitLength(TokenKind.punctuation, 2);
      value = false;
      return;
    }
    final before = s.peek(-1);
    if (isIdentStartUnit(s.peek(1)) &&
        !isIdentPartUnit(before) &&
        before != chCloseParen &&
        before != chCloseBracket &&
        before != chColon) {
      s.emit(TokenKind.variable, s.scanIdentifier(s.pos + 1));
      value = true;
      return;
    }
    s.emitLength(TokenKind.punctuation, 1);
    value = false;
  }

  void _atSign() {
    var j = s.pos + 1;
    if (s.peek(1) == chAt) {
      j++;
    }
    if (j < s.length && isIdentStartUnit(s.unitAt(j))) {
      s.emit(TokenKind.variable, s.scanIdentifier(j));
      value = true;
      return;
    }
    s.emitLength(TokenKind.plain, 1);
    value = false;
  }
}
