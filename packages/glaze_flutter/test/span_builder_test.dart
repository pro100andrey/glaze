import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:glaze_flutter/glaze_flutter.dart';

void main() {
  test('resolveGlazeLanguage resolves explicit, fence, path, and shebang', () {
    expect(resolveGlazeLanguage(language: rustLanguage), rustLanguage);
    expect(resolveGlazeLanguage(fence: 'ts title="a.ts"'), typescriptLanguage);
    expect(resolveGlazeLanguage(path: 'lib/app.py'), pythonLanguage);
    expect(
      resolveGlazeLanguage(firstLine: '#!/usr/bin/env bash'),
      bashLanguage,
    );
    expect(resolveGlazeLanguage(fence: 'unknown-lang'), Language.plain);
    expect(tryResolveGlazeLanguage(fence: 'unknown-lang'), isNull);
  });

  test('plain fast path returns single TextSpan without children list', () {
    final builder = GlazeSpanBuilder(GlazeThemes.githubDark);
    final span = builder.buildLine('plain text only', LineTokens.empty);
    expect(span.text, 'plain text only');
    expect(span.children, isNull);
    expect(span.style, GlazeThemes.githubDark.textStyle);
  });

  test('coalesces adjacent identical styles and bridges ASCII spaces', () {
    const theme = GlazeThemes.oneDark;
    final builder = GlazeSpanBuilder(theme);
    const line = 'static final x';
    final snap = dartLanguage.highlight(line);

    final bridged = builder.buildHighlightedLine(snap, 0);
    final first = bridged.children!.first as TextSpan;
    expect(first.text, 'static final');
    expect(first.style?.color, theme.tokens.keyword?.color);

    final unbridged = builder.buildHighlightedLine(
      snap,
      0,
      bridgeSpaces: false,
    );
    expect(unbridged.children!.length, greaterThan(bridged.children!.length));
    expect((unbridged.children!.first as TextSpan).text, 'static');
  });

  test('does not bridge spaces when style has background or decoration', () {
    final theme = GlazeThemes.oneDark.copyWith(
      tokens: GlazeThemes.oneDark.tokens.copyWith(
        keyword: const TextStyle(
          color: Color(0xFFC678DD),
          backgroundColor: Color(0xFF111111),
        ),
      ),
    ) as GlazeThemeData;
    final builder = GlazeSpanBuilder(theme);
    final snap = dartLanguage.highlight('static final');
    final span = builder.buildHighlightedLine(snap, 0);
    expect((span.children!.first as TextSpan).text, 'static');
    expect((span.children![1] as TextSpan).text, ' ');
    expect((span.children![2] as TextSpan).text, 'final');
  });

  test('merges overlapping overlays in ascending priority order', () {
    final builder = GlazeSpanBuilder(GlazeThemes.githubDark);
    const line = 'abcdefghij';
    final span = builder.buildLine(
      line,
      LineTokens.empty,
      overlays: const [
        GlazeLineOverlay(
          start: 2,
          end: 8,
          style: TextStyle(backgroundColor: Color(0xFF111111)),
        ),
        GlazeLineOverlay(
          start: 4,
          end: 6,
          priority: GlazeOverlayPriority.activeSearchMatch,
          style: TextStyle(
            backgroundColor: Color(0xFF222222),
            fontWeight: FontWeight.w700,
          ),
        ),
      ],
    );
    final children = span.children!.cast<TextSpan>().toList();
    expect(children.map((c) => c.text).join(), line);
    final active = children.firstWhere((c) => c.text == 'ef');
    expect(active.style?.backgroundColor, const Color(0xFF222222));
    expect(active.style?.fontWeight, FontWeight.w700);
    final outer = children.firstWhere((c) => c.text == 'cd');
    expect(outer.style?.backgroundColor, const Color(0xFF111111));
  });

  test('rainbow brackets color code brackets and ignore strings/comments', () {
    const theme = GlazeThemes.oneDark;
    final builder = GlazeSpanBuilder(theme);
    const line = 'f(a[0], "()") /* ( */ )';
    final snap = dartLanguage.highlight(line);
    final result = builder.buildLineWithBrackets(line, snap.lineTokens(0));
    final spans = result.span.children!.cast<TextSpan>().toList();
    expect(spans.map((s) => s.text).join(), line);
    final openParen = spans.firstWhere((s) => s.text == '(');
    expect(openParen.style?.color, GlazeBracketPalette.dark.colorAt(0));
    final openBracket = spans.firstWhere((s) => s.text == '[');
    expect(openBracket.style?.color, GlazeBracketPalette.dark.colorAt(1));
    final strSpan = spans.firstWhere((s) => s.text?.contains('"()"') ?? false);
    expect(strSpan.style?.color, theme.tokens.string?.color);
    final unmatched = spans.lastWhere((s) => s.text == ')');
    expect(unmatched.style?.color, GlazeBracketPalette.dark.unmatchedColor);
    expect(result.endBracketDepth, 0);
  });

  test('clips horizontal column range identically across sources', () {
    final builder = GlazeSpanBuilder(GlazeThemes.githubDark);
    const line = 'final value = 42; // trailing comment';
    final snap = dartLanguage.highlight(line);
    final highlighter = Highlighter.fromString(dartLanguage, line);

    final fromTokens = builder.buildLine(
      line,
      snap.lineTokens(0),
      startCol: 6,
      endCol: 20,
    );
    final fromSnap = builder.buildHighlightedLine(
      snap,
      0,
      startCol: 6,
      endCol: 20,
    );
    final fromHighlighter = builder.buildHighlighterLine(
      highlighter,
      0,
      startCol: 6,
      endCol: 20,
    );
    expect(fromTokens.toPlainText(), line.substring(6, 20));
    expect(fromSnap.toPlainText(), fromTokens.toPlainText());
    expect(fromHighlighter.toPlainText(), fromTokens.toPlainText());
  });

  test('tracks multi-line rainbow bracket depth across lines and helpers', () {
    const theme = GlazeThemes.oneDark;
    final builder = GlazeSpanBuilder(theme);
    const code = 'void main() {\n  print(1);\n}\n}';
    final snap = dartLanguage.highlight(code);
    final highlighter = Highlighter.fromString(dartLanguage, code);
    addTearDown(highlighter.dispose);

    final depthAfterLine0Snap = builder.advanceHighlightedBracketDepth(
      snap,
      0,
      0,
    );
    final depthAfterLine0Hl = builder.advanceHighlighterBracketDepth(
      highlighter,
      0,
      0,
    );
    expect(depthAfterLine0Snap, 1);
    expect(depthAfterLine0Hl, 1);

    final depthAfterLine1Snap = builder.advanceHighlightedBracketDepth(
      snap,
      1,
      depthAfterLine0Snap,
    );
    final depthAfterLine1Hl = builder.advanceHighlighterBracketDepth(
      highlighter,
      1,
      depthAfterLine0Hl,
    );
    expect(depthAfterLine1Snap, 1);
    expect(depthAfterLine1Hl, 1);

    final line2Snap = builder.buildHighlightedLineWithBrackets(
      snap,
      2,
      initialBracketDepth: depthAfterLine1Snap,
    );
    final line2Hl = builder.buildHighlighterLineWithBrackets(
      highlighter,
      2,
      initialBracketDepth: depthAfterLine1Hl,
    );
    expect(line2Snap.endBracketDepth, 0);
    expect(line2Hl.endBracketDepth, 0);
    expect(line2Snap.span.style?.color, GlazeBracketPalette.dark.colorAt(0));
    expect(line2Hl.span.style?.color, GlazeBracketPalette.dark.colorAt(0));

    final unmatched = builder.buildHighlightedLineWithBrackets(
      snap,
      3,
      initialBracketDepth: line2Snap.endBracketDepth,
    );
    expect(
      unmatched.span.style?.color,
      GlazeBracketPalette.dark.unmatchedColor,
    );

    final speculative = builder.buildHighlightedLineWithBrackets(
      snap,
      3,
      initialBracketDepth: line2Snap.endBracketDepth,
      allowUnmatchedBrackets: false,
    );
    expect(speculative.span.style?.color, GlazeBracketPalette.dark.colorAt(0));
  });

  test('equal-priority overlays merge stably in list order', () {
    final builder = GlazeSpanBuilder(GlazeThemes.githubDark);
    final span = builder.buildLine(
      'abcd',
      LineTokens.empty,
      overlays: const [
        GlazeLineOverlay(
          start: 0,
          end: 4,
          style: TextStyle(
            backgroundColor: Color(0xFF111111),
            fontWeight: FontWeight.w700,
          ),
        ),
        GlazeLineOverlay(
          start: 1,
          end: 3,
          style: TextStyle(backgroundColor: Color(0xFF222222)),
        ),
      ],
    );
    final children = span.children!.cast<TextSpan>().toList();
    expect(children[0].text, 'a');
    expect(children[0].style?.backgroundColor, const Color(0xFF111111));
    expect(children[1].text, 'bc');
    expect(children[1].style?.backgroundColor, const Color(0xFF222222));
    expect(children[1].style?.fontWeight, FontWeight.w700);
    expect(children[2].text, 'd');
    expect(children[2].style?.backgroundColor, const Color(0xFF111111));
  });
}
