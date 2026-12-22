/// Compact character-class lookup table for code units `0..255`.
library;

import 'dart:typed_data';

/// Space (`0x20`) or horizontal tab (`0x09`).
const int charBlank = 1 << 0;

/// ASCII decimal digit (`0`–`9`).
const int charDigit = 1 << 1;

/// ASCII hexadecimal digit (`0`–`9`, `a`–`f`, `A`–`F`).
const int charHex = 1 << 2;

/// ASCII octal digit (`0`–`7`).
const int charOctal = 1 << 3;

/// ASCII lowercase letter (`a`–`z`).
const int charLower = 1 << 4;

/// ASCII uppercase letter (`A`–`Z`).
const int charUpper = 1 << 5;

/// ASCII letter or `_`.
const int charAsciiIdentStart = 1 << 6;

/// ASCII letter, digit, or `_`.
const int charAsciiIdentPart = 1 << 7;

/// Identifier start including non-ASCII code units.
const int charIdentStart = 1 << 8;

/// Identifier continuation including non-ASCII code units.
const int charIdentPart = 1 << 9;

/// Identifier start including `$` (Dart, JavaScript, TypeScript).
const int charDollarIdentStart = 1 << 10;

/// Identifier continuation including `$`.
const int charDollarIdentPart = 1 << 11;

/// Line break character (`\n` or `\r`).
const int charLineBreak = 1 << 12;

/// C-like operator character: `! % & * + - / < = > ? ^ | ~`.
const int charCOp = 1 << 13;

/// C-like punctuation character: `( ) , . : ; [ ]`.
const int charCPunct = 1 << 14;

/// Digit or `_` numeric separator.
const int charDigitSep = 1 << 15;

/// Lookup table mapping code units `0..255` to bitmasks.
///
/// Units from `0x80` on carry [nonAsciiIdentFlags], so any byte is a valid
/// index even if a caller breaks the promise of an all-ASCII buffer.
final Uint16List asciiFlags = _buildAsciiFlags();

/// Flag mask applied to any code unit `>= 0x80`.
const int nonAsciiIdentFlags =
    charIdentStart | charIdentPart | charDollarIdentStart | charDollarIdentPart;

Uint16List _buildAsciiFlags() {
  final t = Uint16List(256)..fillRange(128, 256, nonAsciiIdentFlags);
  t[0x20] |= charBlank;
  t[0x09] |= charBlank;
  t[0x0A] |= charLineBreak;
  t[0x0D] |= charLineBreak;
  t[0x5F] |=
      charAsciiIdentStart |
      charAsciiIdentPart |
      charIdentStart |
      charIdentPart |
      charDollarIdentStart |
      charDollarIdentPart |
      charDigitSep;
  t[0x24] |= charDollarIdentStart | charDollarIdentPart;
  for (var c = 0x30; c <= 0x39; c++) {
    t[c] |=
        charDigit |
        charHex |
        charAsciiIdentPart |
        charIdentPart |
        charDollarIdentPart |
        charDigitSep;
    if (c <= 0x37) {
      t[c] |= charOctal;
    }
  }
  for (var c = 0x61; c <= 0x7A; c++) {
    t[c] |=
        charLower |
        charAsciiIdentStart |
        charAsciiIdentPart |
        charIdentStart |
        charIdentPart |
        charDollarIdentStart |
        charDollarIdentPart;
    if (c <= 0x66) {
      t[c] |= charHex;
    }
  }
  for (var c = 0x41; c <= 0x5A; c++) {
    t[c] |=
        charUpper |
        charAsciiIdentStart |
        charAsciiIdentPart |
        charIdentStart |
        charIdentPart |
        charDollarIdentStart |
        charDollarIdentPart;
    if (c <= 0x46) {
      t[c] |= charHex;
    }
  }
  for (final c in const [
    0x21, 0x25, 0x26, 0x2A, 0x2B, 0x2D, 0x2F, // ! % & * + - /
    0x3C, 0x3D, 0x3E, 0x3F, 0x5E, 0x7C, 0x7E, // < = > ? ^ | ~
  ]) {
    t[c] |= charCOp;
  }
  for (final c in const [
    0x28, 0x29, 0x2C, 0x2E, 0x3A, 0x3B, 0x5B, 0x5D, // ( ) , . : ; [ ]
  ]) {
    t[c] |= charCPunct;
  }
  return t;
}

/// Returns the character-class bitmask for [unit] (`-1` outside line returns
/// `0`).
@pragma('vm:prefer-inline')
@pragma('vm:unsafe:no-bounds-checks')
int charFlagsOf(int unit) => unit >= 0 && unit < 128
    ? asciiFlags[unit]
    : (unit >= 0x80 ? nonAsciiIdentFlags : 0);

/// Whether [unit] is space (`0x20`) or tab (`0x09`).
@pragma('vm:prefer-inline')
bool isBlankUnit(int unit) => unit == 0x20 || unit == 0x09;

/// Whether [unit] is an ASCII decimal digit (`0`–`9`).
@pragma('vm:prefer-inline')
bool isDigitUnit(int unit) => unit >= 0x30 && unit <= 0x39;

/// Whether [unit] is an ASCII hexadecimal digit.
@pragma('vm:prefer-inline')
bool isHexUnit(int unit) =>
    unit >= 0 && unit < 128 && (asciiFlags[unit] & charHex) != 0;

/// Whether [unit] is an ASCII octal digit (`0`–`7`).
@pragma('vm:prefer-inline')
bool isOctalUnit(int unit) => unit >= 0x30 && unit <= 0x37;

/// Whether [unit] is an ASCII lowercase letter (`a`–`z`).
@pragma('vm:prefer-inline')
bool isLowerUnit(int unit) => unit >= 0x61 && unit <= 0x7A;

/// Whether [unit] is an ASCII uppercase letter (`A`–`Z`).
@pragma('vm:prefer-inline')
bool isUpperUnit(int unit) => unit >= 0x41 && unit <= 0x5A;

/// Whether [unit] is an ASCII letter (`a`–`z` or `A`–`Z`).
@pragma('vm:prefer-inline')
bool isAlphaUnit(int unit) =>
    unit >= 0 &&
    unit < 128 &&
    (asciiFlags[unit] & (charLower | charUpper)) != 0;

/// Whether [unit] starts an identifier (`a`–`z`, `A`–`Z`, `_`, or non-ASCII).
@pragma('vm:prefer-inline')
bool isIdentStartUnit(int unit) => unit >= 0 && unit < 128
    ? (asciiFlags[unit] & charIdentStart) != 0
    : unit >= 0x80;

/// Whether [unit] continues an identifier (start char or ASCII digit).
@pragma('vm:prefer-inline')
bool isIdentPartUnit(int unit) => unit >= 0 && unit < 128
    ? (asciiFlags[unit] & charIdentPart) != 0
    : unit >= 0x80;

/// Whether [unit] starts an ASCII identifier (`a`–`z`, `A`–`Z`, or `_`).
@pragma('vm:prefer-inline')
bool isAsciiIdentStartUnit(int unit) =>
    unit >= 0 && unit < 128 && (asciiFlags[unit] & charAsciiIdentStart) != 0;

/// Whether [unit] continues an ASCII identifier.
@pragma('vm:prefer-inline')
bool isAsciiIdentPartUnit(int unit) =>
    unit >= 0 && unit < 128 && (asciiFlags[unit] & charAsciiIdentPart) != 0;

/// Folds ASCII uppercase letters (`A`–`Z`) to lowercase; leaves others
/// unchanged.
@pragma('vm:prefer-inline')
int foldAscii(int unit) => unit >= 0x41 && unit <= 0x5A ? unit | 0x20 : unit;

/// Whether `[from, to)` of [s] starts with an uppercase ASCII letter after
/// any leading `_` or `$` characters.
bool startsWithCapital(String s, int from, int to) {
  for (var i = from; i < to; i++) {
    final unit = s.codeUnitAt(i);
    if (unit != 0x5F && unit != 0x24) {
      return unit >= 0x41 && unit <= 0x5A;
    }
  }
  return false;
}

/// Whether `[from, to)` of ASCII [bytes] starts with an uppercase letter
/// after any leading `_` or `$` bytes.
bool startsWithCapitalAscii(Uint8List bytes, int from, int to) {
  for (var i = from; i < to; i++) {
    final unit = bytes[i];
    if (unit != 0x5F && unit != 0x24) {
      return unit >= 0x41 && unit <= 0x5A;
    }
  }
  return false;
}

/// Whether `[from, to)` of [s] equals [word] without allocating a substring.
@pragma('vm:prefer-inline')
bool wordIs(String s, int from, int to, String word) =>
    to - from == word.length && s.startsWith(word, from);
