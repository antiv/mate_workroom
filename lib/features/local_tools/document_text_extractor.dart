import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:xml/xml.dart';

class DocumentExtractionResult {
  const DocumentExtractionResult({
    required this.content,
    required this.format,
    this.pageCount,
  });

  final String content;
  final String format;
  final int? pageCount;
}

class DocumentExtractionException implements Exception {
  const DocumentExtractionException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Extracts readable text from local documents:
/// - Plain text / code / JSON / CSV / Markdown / XML / HTML
/// - PDF (macOS native PDFKit channel, with `pdftotext` CLI fallback)
/// - Office Open XML (`.docx`, `.xlsx`, `.pptx`) in pure Dart (`archive` + `xml`)
/// - `.rtf`, `.doc`, `.odt` on macOS via built-in `textutil`
class DocumentTextExtractor {
  static const _channel =
      MethodChannel('rs.antonijevic.mate.desktop/document_extractor');

  static const Set<String> _unsupportedBinaryExts = {
    '.png',
    '.jpg',
    '.jpeg',
    '.gif',
    '.webp',
    '.bmp',
    '.ico',
    '.mp3',
    '.wav',
    '.mp4',
    '.mov',
    '.avi',
    '.zip',
    '.tar',
    '.gz',
    '.7z',
    '.rar',
    '.dmg',
    '.exe',
    '.dll',
    '.so',
    '.dylib',
  };

  static Future<DocumentExtractionResult> extractFromFile(File file) async {
    final ext = p.extension(file.path).toLowerCase();

    if (_unsupportedBinaryExts.contains(ext)) {
      throw DocumentExtractionException(
        'Unsupported binary file ($ext). Do not retry local_read_file on this file; inform the user or ask them to attach it in chat.',
      );
    }

    if (ext == '.pdf') {
      return _extractPdf(file);
    }
    if (ext == '.docx') {
      return _extractDocx(file);
    }
    if (ext == '.xlsx') {
      return _extractXlsx(file);
    }
    if (ext == '.pptx') {
      return _extractPptx(file);
    }
    if ((ext == '.rtf' || ext == '.doc' || ext == '.odt') && Platform.isMacOS) {
      return _extractViaMacOsTextutil(file, ext);
    }

    // Default: UTF-8 plain text / source code
    try {
      final bytes = await file.readAsBytes();
      final text = utf8.decode(bytes, allowMalformed: false);
      return DocumentExtractionResult(
        content: text,
        format: ext.isEmpty ? 'text' : ext.substring(1),
      );
    } on FormatException {
      throw const DocumentExtractionException(
        'File is binary / not valid UTF-8 text and cannot be read with local_read_file. Do not retry on this file; inform the user.',
      );
    }
  }

  static Future<DocumentExtractionResult> _extractPdf(File file) async {
    if (Platform.isMacOS) {
      try {
        final raw = await _channel.invokeMapMethod<String, dynamic>(
          'extractPdfText',
          {'path': file.path},
        );
        if (raw != null) {
          final text = (raw['text'] as String?) ?? '';
          final pageCount = (raw['page_count'] as num?)?.toInt();
          if (text.trim().isEmpty) {
            return DocumentExtractionResult(
              content:
                  '[PDF has ${pageCount ?? 0} page(s) with no extractable text — likely a scanned image PDF.]',
              format: 'pdf',
              pageCount: pageCount,
            );
          }
          return DocumentExtractionResult(
            content: text,
            format: 'pdf',
            pageCount: pageCount,
          );
        }
      } on MissingPluginException {
        // Running in Dart VM unit tests; fall through to CLI fallback.
      } on PlatformException catch (e) {
        throw DocumentExtractionException(
          'Failed to extract PDF text: ${e.message ?? e.code}',
        );
      }
    }

    // Cross-platform fallback via `pdftotext` (Poppler) if installed.
    try {
      final proc = await Process.run('pdftotext', [file.path, '-']);
      if (proc.exitCode == 0) {
        return DocumentExtractionResult(
          content: proc.stdout.toString(),
          format: 'pdf',
        );
      }
    } catch (_) {}

    throw const DocumentExtractionException(
      'Could not extract PDF text on this platform. Install pdftotext or attach the PDF directly in chat.',
    );
  }

  static Future<DocumentExtractionResult> _extractDocx(File file) async {
    final bytes = await file.readAsBytes();
    final archive = ZipDecoder().decodeBytes(bytes);
    final docEntry = archive.findFile('word/document.xml');
    if (docEntry == null) {
      throw const DocumentExtractionException(
        'Invalid .docx file: missing word/document.xml.',
      );
    }

    final xmlStr = utf8.decode(docEntry.content as List<int>);
    final doc = XmlDocument.parse(xmlStr);
    final paragraphs = <String>[];

    for (final pNode in doc.findAllElements('p', namespaceUri: '*')) {
      final buf = StringBuffer();
      for (final tNode in pNode.findAllElements('t', namespaceUri: '*')) {
        buf.write(tNode.innerText);
      }
      final line = buf.toString().trim();
      if (line.isNotEmpty) {
        paragraphs.add(line);
      }
    }

    return DocumentExtractionResult(
      content: paragraphs.join('\n\n'),
      format: 'docx',
    );
  }

  static Future<DocumentExtractionResult> _extractXlsx(File file) async {
    final bytes = await file.readAsBytes();
    final archive = ZipDecoder().decodeBytes(bytes);

    final sharedStrings = <String>[];
    final ssEntry = archive.findFile('xl/sharedStrings.xml');
    if (ssEntry != null) {
      final ssDoc = XmlDocument.parse(utf8.decode(ssEntry.content as List<int>));
      for (final si in ssDoc.findAllElements('si', namespaceUri: '*')) {
        final buf = StringBuffer();
        for (final t in si.findAllElements('t', namespaceUri: '*')) {
          buf.write(t.innerText);
        }
        sharedStrings.add(buf.toString());
      }
    }

    final sheetFiles = archive.files
        .where((f) =>
            f.isFile &&
            f.name.startsWith('xl/worksheets/sheet') &&
            f.name.endsWith('.xml'))
        .toList()
      ..sort((a, b) => a.name.compareTo(b.name));

    if (sheetFiles.isEmpty) {
      throw const DocumentExtractionException(
        'Invalid .xlsx file: no worksheets found.',
      );
    }

    final out = StringBuffer();
    for (var i = 0; i < sheetFiles.length; i++) {
      final sheet = sheetFiles[i];
      if (i > 0) out.writeln();
      out.writeln('--- Sheet ${i + 1} (${p.basenameWithoutExtension(sheet.name)}) ---');
      final sheetDoc =
          XmlDocument.parse(utf8.decode(sheet.content as List<int>));
      for (final row in sheetDoc.findAllElements('row', namespaceUri: '*')) {
        final cells = <String>[];
        for (final cell in row.findAllElements('c', namespaceUri: '*')) {
          final type = cell.getAttribute('t');
          if (type == 'inlineStr') {
            final t = cell.findAllElements('t', namespaceUri: '*').map((e) => e.innerText).join();
            cells.add(t);
          } else {
            final vNode = cell.findElements('v', namespaceUri: '*').firstOrNull;
            final rawVal = vNode?.innerText ?? '';
            if (type == 's') {
              final idx = int.tryParse(rawVal);
              cells.add(
                (idx != null && idx >= 0 && idx < sharedStrings.length)
                    ? sharedStrings[idx]
                    : rawVal,
              );
            } else {
              cells.add(rawVal);
            }
          }
        }
        if (cells.any((c) => c.trim().isNotEmpty)) {
          out.writeln(cells.join('\t'));
        }
      }
    }

    return DocumentExtractionResult(
      content: out.toString().trimRight(),
      format: 'xlsx',
    );
  }

  static Future<DocumentExtractionResult> _extractPptx(File file) async {
    final bytes = await file.readAsBytes();
    final archive = ZipDecoder().decodeBytes(bytes);

    final slideRegex = RegExp(r'^ppt/slides/slide(\d+)\.xml$');
    final slides = archive.files
        .where((f) => f.isFile && slideRegex.hasMatch(f.name))
        .toList()
      ..sort((a, b) {
        final na = int.parse(slideRegex.firstMatch(a.name)!.group(1)!);
        final nb = int.parse(slideRegex.firstMatch(b.name)!.group(1)!);
        return na.compareTo(nb);
      });

    if (slides.isEmpty) {
      throw const DocumentExtractionException(
        'Invalid .pptx file: no slides found.',
      );
    }

    final out = StringBuffer();
    for (var i = 0; i < slides.length; i++) {
      final doc = XmlDocument.parse(utf8.decode(slides[i].content as List<int>));
      final lines = doc
          .findAllElements('t', namespaceUri: '*')
          .map((e) => e.innerText.trim())
          .where((s) => s.isNotEmpty)
          .toList();
      if (lines.isNotEmpty) {
        if (out.isNotEmpty) out.writeln();
        out.writeln('--- Slide ${i + 1} ---');
        out.writeln(lines.join('\n'));
      }
    }

    return DocumentExtractionResult(
      content: out.toString().trimRight(),
      format: 'pptx',
      pageCount: slides.length,
    );
  }

  static Future<DocumentExtractionResult> _extractViaMacOsTextutil(
    File file,
    String ext,
  ) async {
    final proc = await Process.run(
      '/usr/bin/textutil',
      ['-convert', 'txt', '-stdout', file.path],
    );
    if (proc.exitCode != 0) {
      throw DocumentExtractionException(
        'Could not convert $ext document: ${proc.stderr}',
      );
    }
    return DocumentExtractionResult(
      content: proc.stdout.toString(),
      format: ext.substring(1),
    );
  }
}
