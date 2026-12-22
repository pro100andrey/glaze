/// Isolated worker executed by `benchmark/alloc_benchmark.dart` so VM Service
/// allocation profiling never mixes RPC/JSON traffic with glaze hot loops.
library;

import 'dart:convert';
import 'dart:developer';
import 'dart:isolate';

import 'package:glaze/glaze.dart';

const _lines = 12000;

final class _RunAcc {
  var value = 0;
}

void _onVisitRun(_RunAcc acc, int start, int end, TokenKind kind) {
  acc.value += end - start + kind.index;
}

const _dartChunk = r'''
/// Doc comment line.
final class Item {
  const Item(this.id);
  final int id;
  int hash(int x) => (x * 31 + id + 1_000) & 0x3FFFFFFF;
  String format() => 'item=$id';
}
''';

String _buildText(int lines, String prefix) {
  final chunkLines = '\n'.allMatches(_dartChunk).length;
  final repeats = (lines + chunkLines - 1) ~/ chunkLines;
  final buf = StringBuffer(prefix);
  for (var i = 0; i < repeats; i++) {
    buf.write(_dartChunk);
  }
  return buf.toString().split('\n').take(lines).join('\n');
}

void main(List<String> args, SendPort parent) {
  final commands = ReceivePort();
  final textA = _buildText(_lines, '//a\n');
  final textB = _buildText(_lines, '//b\n');
  final bytesA = utf8.encode(textA);
  final bytesB = utf8.encode(textB);

  final scrollDoc = SourceDocument.fromString(textA);
  final scrollH = Highlighter(dartLanguage, scrollDoc)..catchUp(1000);

  final utf8DocA = SourceDocument.fromUtf8(bytesA);
  final utf8DocB = SourceDocument.fromUtf8(bytesB);
  final utf8H = Highlighter(dartLanguage, utf8DocA)..catchUp(1000);
  var flip = false;

  final editableDoc = EditableSourceDocument(textA);
  final editableH = Highlighter(dartLanguage, editableDoc)..catchUp(1000);
  for (var line = 0; line < 60; line++) {
    editableH.lineTokenCount(line);
  }
  var editFlip = false;

  var scrollChecksum = 0;
  var catchUpChecksum = 0;
  var editChecksum = 0;
  final runAcc = _RunAcc();

  void runScroll() {
    var acc = 0;
    for (var start = 0; start < 4000; start += 60) {
      for (var line = start; line < start + 60; line++) {
        acc += scrollH.lineTokenCount(line);
      }
    }
    scrollChecksum ^= acc;
  }

  void runCatchUp() {
    flip = !flip;
    utf8H
      ..updateSource(flip ? utf8DocB : utf8DocA)
      ..catchUp(1000);
    catchUpChecksum ^= utf8H.isCaughtUp ? 1 : 0;
  }

  void runEdit() {
    runAcc.value = 0;
    for (var step = 0; step < 50; step++) {
      editFlip = !editFlip;
      editableDoc.replaceRange(0, 1, editFlip ? ' ' : '/');
      for (var line = 0; line < 60; line++) {
        editableH.visitLineRuns(line, runAcc, _onVisitRun);
      }
    }
    editChecksum ^= runAcc.value;
  }

  commands.listen((message) {
    final cmd = message as int;
    if (cmd == 0) {
      for (var i = 0; i < 10; i++) {
        runScroll();
        runCatchUp();
        runEdit();
      }
      parent.send(scrollChecksum ^ catchUpChecksum ^ editChecksum);
    } else if (cmd == 1) {
      runScroll();
      parent.send(scrollChecksum);
    } else if (cmd == 2) {
      runCatchUp();
      parent.send(catchUpChecksum);
    } else if (cmd == 3) {
      parent.send(utf8DocA.linesMade + utf8DocB.linesMade + utf8H.linesSliced);
    } else if (cmd == 4) {
      runEdit();
      parent.send(editChecksum);
    } else if (cmd == 9) {
      parent.send(0);
    } else {
      editableH.dispose();
      commands.close();
      parent.send(0);
    }
  });

  parent
    ..send(Service.getIsolateId(Isolate.current))
    ..send(commands.sendPort);
}
