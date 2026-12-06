import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:path/path.dart' as p;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

class DocumentWriteResult {
  const DocumentWriteResult({
    required this.path,
    required this.format,
    required this.bytesWritten,
  });

  final String path;
  final String format;
  final int bytesWritten;
}

/// Writes plain text, PDF (`.pdf`), Word (`.docx`), Excel (`.xlsx`), and
/// PowerPoint (`.pptx`) files locally.
class DocumentWriter {
  static Future<DocumentWriteResult> writeFile({
    required File file,
    required String content,
    String? title,
    List<List<dynamic>>? rows,
  }) async {
    if (!file.parent.existsSync()) {
      await file.parent.create(recursive: true);
    }

    final ext = p.extension(file.path).toLowerCase();
    final List<int> bytes;
    final String format;

    switch (ext) {
      case '.pdf':
        bytes = await _buildPdf(content: content, title: title);
        format = 'pdf';
      case '.docx':
        bytes = _buildDocx(content: content, title: title);
        format = 'docx';
      case '.xlsx':
        bytes = _buildXlsx(content: content, rows: rows);
        format = 'xlsx';
      case '.pptx':
        bytes = _buildPptx(content: content, title: title);
        format = 'pptx';
      default:
        bytes = utf8.encode(content);
        format = ext.isEmpty ? 'text' : ext.substring(1);
    }

    await file.writeAsBytes(bytes, flush: true);
    return DocumentWriteResult(
      path: file.path,
      format: format,
      bytesWritten: bytes.length,
    );
  }

  static pw.ThemeData? _cachedPdfTheme;

  static Future<pw.ThemeData?> _loadUnicodePdfTheme() async {
    if (_cachedPdfTheme != null) return _cachedPdfTheme;

    const regularCandidates = [
      '/System/Library/Fonts/Supplemental/Arial.ttf',
      '/System/Library/Fonts/Supplemental/Arial Unicode.ttf',
      '/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf',
      r'C:\Windows\Fonts\arial.ttf',
    ];
    const boldCandidates = [
      '/System/Library/Fonts/Supplemental/Arial Bold.ttf',
      '/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf',
      r'C:\Windows\Fonts\arialbd.ttf',
    ];

    pw.Font? regular;
    pw.Font? bold;
    for (final path in regularCandidates) {
      final f = File(path);
      if (f.existsSync()) {
        try {
          final bytes = await f.readAsBytes();
          regular = pw.Font.ttf(ByteData.sublistView(bytes));
          break;
        } catch (_) {}
      }
    }
    for (final path in boldCandidates) {
      final f = File(path);
      if (f.existsSync()) {
        try {
          final bytes = await f.readAsBytes();
          bold = pw.Font.ttf(ByteData.sublistView(bytes));
          break;
        } catch (_) {}
      }
    }

    if (regular != null) {
      _cachedPdfTheme = pw.ThemeData.withFont(
        base: regular,
        bold: bold ?? regular,
      );
    }
    return _cachedPdfTheme;
  }

  static Future<List<int>> _buildPdf({
    required String content,
    String? title,
  }) async {
    final unicodeTheme = await _loadUnicodePdfTheme();
    final doc = pw.Document(title: title, theme: unicodeTheme);
    final lines = const LineSplitter().convert(content);

    final widgets = <pw.Widget>[];
    if (title != null && title.trim().isNotEmpty) {
      widgets.add(
        pw.Padding(
          padding: const pw.EdgeInsets.only(bottom: 14),
          child: pw.Text(
            title.trim(),
            style: pw.TextStyle(
              fontSize: 20,
              fontWeight: pw.FontWeight.bold,
            ),
          ),
        ),
      );
    }

    for (final rawLine in lines) {
      final line = rawLine.trimRight();
      if (line.isEmpty) {
        widgets.add(pw.SizedBox(height: 8));
      } else if (line.startsWith('### ')) {
        widgets.add(
          pw.Padding(
            padding: const pw.EdgeInsets.only(top: 10, bottom: 4),
            child: pw.Text(
              line.substring(4),
              style: pw.TextStyle(
                fontSize: 13,
                fontWeight: pw.FontWeight.bold,
              ),
            ),
          ),
        );
      } else if (line.startsWith('## ')) {
        widgets.add(
          pw.Padding(
            padding: const pw.EdgeInsets.only(top: 12, bottom: 5),
            child: pw.Text(
              line.substring(3),
              style: pw.TextStyle(
                fontSize: 15,
                fontWeight: pw.FontWeight.bold,
              ),
            ),
          ),
        );
      } else if (line.startsWith('# ')) {
        widgets.add(
          pw.Padding(
            padding: const pw.EdgeInsets.only(top: 14, bottom: 6),
            child: pw.Text(
              line.substring(2),
              style: pw.TextStyle(
                fontSize: 18,
                fontWeight: pw.FontWeight.bold,
              ),
            ),
          ),
        );
      } else {
        widgets.add(
          pw.Padding(
            padding: const pw.EdgeInsets.only(bottom: 4),
            child: pw.Text(
              line,
              style: const pw.TextStyle(fontSize: 11, lineSpacing: 2.5),
            ),
          ),
        );
      }
    }

    doc.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(40),
        build: (_) => widgets.isEmpty ? [pw.Text('')] : widgets,
      ),
    );
    return doc.save();
  }

  static List<int> _buildDocx({
    required String content,
    String? title,
  }) {
    final lines = <String>[
      if (title != null && title.trim().isNotEmpty) '# ${title.trim()}',
      ...const LineSplitter().convert(content),
    ];

    final bodyXml = StringBuffer();
    for (final raw in lines) {
      final line = raw.trimRight();
      if (line.isEmpty) {
        bodyXml.writeln('<w:p/>');
        continue;
      }
      final isHeading = line.startsWith('#');
      final text = line.replaceFirst(RegExp(r'^#{1,3}\s+'), '');
      final escaped = _xmlEscape(text);
      if (isHeading) {
        bodyXml.writeln(
          '<w:p><w:r><w:rPr><w:b/><w:sz w:val="32"/></w:rPr>'
          '<w:t xml:space="preserve">$escaped</w:t></w:r></w:p>',
        );
      } else {
        bodyXml.writeln(
          '<w:p><w:r><w:t xml:space="preserve">$escaped</w:t></w:r></w:p>',
        );
      }
    }

    final documentXml = '''<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main">
  <w:body>
    $bodyXml
    <w:sectPr/>
  </w:body>
</w:document>''';

    const contentTypesXml = '''<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">
  <Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>
  <Default Extension="xml" ContentType="application/xml"/>
  <Override PartName="/word/document.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/>
</Types>''';

    const relsXml = '''<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
  <Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="word/document.xml"/>
</Relationships>''';

    const docRelsXml = '''<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"/>''';

    final archive = Archive()
      ..addFile(ArchiveFile.string('[Content_Types].xml', contentTypesXml))
      ..addFile(ArchiveFile.string('_rels/.rels', relsXml))
      ..addFile(ArchiveFile.string('word/document.xml', documentXml))
      ..addFile(ArchiveFile.string('word/_rels/document.xml.rels', docRelsXml));

    return ZipEncoder().encode(archive);
  }

  static List<int> _buildXlsx({
    required String content,
    List<List<dynamic>>? rows,
  }) {
    final parsedRows = <List<String>>[];
    if (rows != null && rows.isNotEmpty) {
      for (final r in rows) {
        parsedRows.add(r.map((e) => e?.toString() ?? '').toList());
      }
    } else {
      for (final raw in const LineSplitter().convert(content)) {
        if (raw.trim().isEmpty) continue;
        final cells = raw.contains('\t') ? raw.split('\t') : raw.split(',');
        parsedRows.add(cells.map((c) => c.trim()).toList());
      }
    }

    final sheetRowsXml = StringBuffer();
    for (var rIdx = 0; rIdx < parsedRows.length; rIdx++) {
      final rowNum = rIdx + 1;
      sheetRowsXml.write('<row r="$rowNum">');
      final cells = parsedRows[rIdx];
      for (var cIdx = 0; cIdx < cells.length; cIdx++) {
        final colRef = '${_excelColumnName(cIdx)}$rowNum';
        final val = cells[cIdx];
        final asNum = num.tryParse(val);
        if (asNum != null) {
          sheetRowsXml.write('<c r="$colRef"><v>$asNum</v></c>');
        } else {
          sheetRowsXml.write(
            '<c r="$colRef" t="inlineStr"><is><t>${_xmlEscape(val)}</t></is></c>',
          );
        }
      }
      sheetRowsXml.writeln('</row>');
    }

    final sheetXml = '''<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">
  <sheetData>
    $sheetRowsXml
  </sheetData>
</worksheet>''';

    const workbookXml = '''<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"
          xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">
  <sheets>
    <sheet name="Sheet1" sheetId="1" r:id="rId1"/>
  </sheets>
</workbook>''';

    const workbookRelsXml = '''<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
  <Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet1.xml"/>
</Relationships>''';

    const relsXml = '''<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
  <Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="xl/workbook.xml"/>
</Relationships>''';

    const contentTypesXml = '''<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">
  <Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>
  <Default Extension="xml" ContentType="application/xml"/>
  <Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/>
  <Override PartName="/xl/worksheets/sheet1.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/>
</Types>''';

    final archive = Archive()
      ..addFile(ArchiveFile.string('[Content_Types].xml', contentTypesXml))
      ..addFile(ArchiveFile.string('_rels/.rels', relsXml))
      ..addFile(ArchiveFile.string('xl/workbook.xml', workbookXml))
      ..addFile(ArchiveFile.string('xl/_rels/workbook.xml.rels', workbookRelsXml))
      ..addFile(ArchiveFile.string('xl/worksheets/sheet1.xml', sheetXml));

    return ZipEncoder().encode(archive);
  }

  static List<int> _buildPptx({
    required String content,
    String? title,
  }) {
    final rawSlides = content
        .split(RegExp(r'\n\s*---\s*\n'))
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .toList();
    if (rawSlides.isEmpty) {
      rawSlides.add(title?.trim().isNotEmpty == true ? title!.trim() : '');
    }

    final archive = Archive();
    final contentOverrides = StringBuffer();
    final slideIdsXml = StringBuffer();
    final presRelsXml = StringBuffer();

    for (var i = 0; i < rawSlides.length; i++) {
      final num = i + 1;
      final paragraphs = const LineSplitter()
          .convert(rawSlides[i])
          .map((line) =>
              '<a:p><a:r><a:rPr lang="en-US" sz="2000"/><a:t>${_xmlEscape(line)}</a:t></a:r></a:p>')
          .join('\n');

      final slideXml = '''<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<p:sld xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main"
       xmlns:p="http://schemas.openxmlformats.org/presentationml/2006/main">
  <p:cSld>
    <p:spTree>
      <p:nvGrpSpPr><p:cNvPr id="1" name=""/><p:cNvGrpSpPr/><p:nvPr/></p:nvGrpSpPr>
      <p:grpSpPr/>
      <p:sp>
        <p:nvSpPr><p:cNvPr id="2" name="Content"/><p:cNvSpPr txBox="1"/><p:nvPr/></p:nvSpPr>
        <p:spPr>
          <a:xfrm><a:off x="457200" y="457200"/><a:ext cx="8229600" cy="5943600"/></a:xfrm>
          <a:prstGeom prst="rect"><a:avLst/></a:prstGeom>
        </p:spPr>
        <p:txBody>
          <a:bodyPr wrap="square"/>
          <a:lstStyle/>
          $paragraphs
        </p:txBody>
      </p:sp>
    </p:spTree>
  </p:cSld>
</p:sld>''';

      archive.addFile(ArchiveFile.string('ppt/slides/slide$num.xml', slideXml));
      contentOverrides.writeln(
        '  <Override PartName="/ppt/slides/slide$num.xml" ContentType="application/vnd.openxmlformats-officedocument.presentationml.slide+xml"/>',
      );
      slideIdsXml.writeln('    <p:sldId id="${255 + num}" r:id="rId$num"/>');
      presRelsXml.writeln(
        '  <Relationship Id="rId$num" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/slide" Target="slides/slide$num.xml"/>',
      );
    }

    final contentTypesXml = '''<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">
  <Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>
  <Default Extension="xml" ContentType="application/xml"/>
  <Override PartName="/ppt/presentation.xml" ContentType="application/vnd.openxmlformats-officedocument.presentationml.presentation.main+xml"/>
$contentOverrides</Types>''';

    const relsXml = '''<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
  <Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="ppt/presentation.xml"/>
</Relationships>''';

    final presentationXml = '''<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<p:presentation xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main"
                xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships"
                xmlns:p="http://schemas.openxmlformats.org/presentationml/2006/main">
  <p:sldIdLst>
$slideIdsXml  </p:sldIdLst>
  <p:sldSz cx="9144000" cy="6858000" type="screen4x3"/>
  <p:notesSz cx="6858000" cy="9144000"/>
</p:presentation>''';

    final presRelsDoc = '''<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
$presRelsXml</Relationships>''';

    archive
      ..addFile(ArchiveFile.string('[Content_Types].xml', contentTypesXml))
      ..addFile(ArchiveFile.string('_rels/.rels', relsXml))
      ..addFile(ArchiveFile.string('ppt/presentation.xml', presentationXml))
      ..addFile(
          ArchiveFile.string('ppt/_rels/presentation.xml.rels', presRelsDoc));

    return ZipEncoder().encode(archive);
  }

  static String _excelColumnName(int index) {
    var n = index + 1;
    final chars = <int>[];
    while (n > 0) {
      final rem = (n - 1) % 26;
      chars.add(65 + rem);
      n = (n - 1) ~/ 26;
    }
    return String.fromCharCodes(chars.reversed);
  }

  static String _xmlEscape(String input) => input
      .replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;')
      .replaceAll('>', '&gt;')
      .replaceAll('"', '&quot;')
      .replaceAll("'", '&apos;');
}
