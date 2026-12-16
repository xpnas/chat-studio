import 'dart:io';
import 'package:chatstudio/l10n_catalog.dart';
import 'package:flutter_test/flutter_test.dart';

class _StringLiteral {
  const _StringLiteral({
    required this.file,
    required this.line,
    required this.value,
    required this.startOffset,
    required this.hasInterpolation,
  });

  final String file;
  final int line;
  final String value;
  final int startOffset;
  final bool hasInterpolation;
}

final _hanPattern = RegExp(r'[\u4e00-\u9fff]');
final _trCallPattern = RegExp(
  r'(?:context\.tr|l10n\.t|l10n\.format|\.tr|\.t|\.format)\(\s*$',
);

/// Minimal Dart lexical scanner that extracts string literals outside comments
/// and preserves interpolation boundaries accurately.
List<_StringLiteral> _scanStrings(String path, String source) {
  final results = <_StringLiteral>[];
  var i = 0;
  var line = 1;
  final n = source.length;

  void advance([int count = 1]) {
    for (var k = 0; k < count && i < n; k++) {
      if (source.codeUnitAt(i) == 0x0A) line++;
      i++;
    }
  }

  String unescape(String raw, bool isRaw) {
    if (isRaw) return raw;
    return raw
        .replaceAll(r'\n', '\n')
        .replaceAll(r'\r', '\r')
        .replaceAll(r'\t', '\t')
        .replaceAll(r"\'", "'")
        .replaceAll(r'\"', '"')
        .replaceAll(r'\\', '\\');
  }

  void scanCode({int stopAtBraceDepth = -1}) {
    var braceDepth = 0;
    while (i < n) {
      final ch = source.codeUnitAt(i);
      if (stopAtBraceDepth >= 0) {
        if (ch == 0x7B /* { */ ) {
          braceDepth++;
          advance();
          continue;
        }
        if (ch == 0x7D /* } */ ) {
          if (braceDepth == 0) return;
          braceDepth--;
          advance();
          continue;
        }
      }
      // Line comment
      if (ch == 0x2F && i + 1 < n && source.codeUnitAt(i + 1) == 0x2F) {
        while (i < n && source.codeUnitAt(i) != 0x0A) {
          advance();
        }
        continue;
      }
      // Block comment
      if (ch == 0x2F && i + 1 < n && source.codeUnitAt(i + 1) == 0x2A) {
        advance(2);
        var depth = 1;
        while (i < n && depth > 0) {
          if (source.codeUnitAt(i) == 0x2F &&
              i + 1 < n &&
              source.codeUnitAt(i + 1) == 0x2A) {
            depth++;
            advance(2);
          } else if (source.codeUnitAt(i) == 0x2A &&
              i + 1 < n &&
              source.codeUnitAt(i + 1) == 0x2F) {
            depth--;
            advance(2);
          } else {
            advance();
          }
        }
        continue;
      }
      // Raw or regular string
      var isRaw = false;
      var quoteChar = 0;
      if (ch == 0x72 /* r */ &&
          i + 1 < n &&
          (source.codeUnitAt(i + 1) == 0x27 ||
              source.codeUnitAt(i + 1) == 0x22)) {
        isRaw = true;
        quoteChar = source.codeUnitAt(i + 1);
      } else if (ch == 0x27 /* ' */ || ch == 0x22 /* " */ ) {
        quoteChar = ch;
      }
      if (quoteChar != 0) {
        final startOffset = i;
        final startLine = line;
        if (isRaw) advance();
        final triple =
            i + 2 < n &&
            source.codeUnitAt(i + 1) == quoteChar &&
            source.codeUnitAt(i + 2) == quoteChar;
        advance(triple ? 3 : 1);
        final buf = StringBuffer();
        var hasInterpolation = false;
        while (i < n) {
          final c = source.codeUnitAt(i);
          if (!isRaw && c == 0x5C /* \ */ ) {
            if (i + 1 < n) {
              buf.write(source.substring(i, i + 2));
              advance(2);
              continue;
            }
          }
          if (!isRaw && c == 0x24 /* $ */ ) {
            hasInterpolation = true;
            if (i + 1 < n && source.codeUnitAt(i + 1) == 0x7B /* { */ ) {
              advance(2);
              scanCode(stopAtBraceDepth: 0);
              if (i < n && source.codeUnitAt(i) == 0x7D) advance();
              continue;
            }
          }
          if (triple) {
            if (c == quoteChar &&
                i + 2 < n &&
                source.codeUnitAt(i + 1) == quoteChar &&
                source.codeUnitAt(i + 2) == quoteChar) {
              advance(3);
              break;
            }
          } else if (c == quoteChar) {
            advance();
            break;
          }
          buf.writeCharCode(c);
          advance();
        }
        results.add(
          _StringLiteral(
            file: path,
            line: startLine,
            value: unescape(buf.toString(), isRaw),
            startOffset: startOffset,
            hasInterpolation: hasInterpolation,
          ),
        );
        continue;
      }
      advance();
    }
  }

  scanCode();
  return results;
}

void main() {
  test(
    'all static UI tr/format keys exist in appEnglishCatalog and no unwrapped UI Chinese remains',
    () {
      final uiDir = Directory('lib/ui');
      expect(uiDir.existsSync(), isTrue);

      final files =
          uiDir
              .listSync(recursive: true)
              .whereType<File>()
              .where((f) => f.path.endsWith('.dart'))
              .toList()
            ..sort((a, b) => a.path.compareTo(b.path));

      final missingKeys = <String>[];
      final bareChinese = <String>[];

      // Native language autonym & data-table literals that are always passed to
      // context.tr(...) at render time (still checked against appEnglishCatalog).
      const nativeAutonyms = <String>{'中文'};

      for (final file in files) {
        final normPath = file.path.replaceAll('\\', '/');
        final source = file.readAsStringSync();
        final literals = _scanStrings(normPath, source);

        for (final lit in literals) {
          if (lit.hasInterpolation) continue;
          final before = source.substring(0, lit.startOffset);
          final isDirectTr = _trCallPattern.hasMatch(before);
          if (isDirectTr) {
            if (!appEnglishCatalog.containsKey(lit.value)) {
              missingKeys.add('$normPath:${lit.line}: "${lit.value}"');
            }
            continue;
          }
          if (_hanPattern.hasMatch(lit.value)) {
            if (nativeAutonyms.contains(lit.value) &&
                normPath.endsWith('language_picker.dart')) {
              continue;
            }
            // Render-time translated lookup tables / status messages MUST still
            // have a registered translation key in appEnglishCatalog.
            if (!appEnglishCatalog.containsKey(lit.value)) {
              bareChinese.add('$normPath:${lit.line}: "${lit.value}"');
            }
          }
        }
      }

      expect(
        missingKeys,
        isEmpty,
        reason: 'Missing appEnglishCatalog keys:\n${missingKeys.join('\n')}',
      );
      expect(
        bareChinese,
        isEmpty,
        reason:
            'Found Chinese UI literals missing from appEnglishCatalog:\n${bareChinese.join('\n')}',
      );
    },
  );
}
