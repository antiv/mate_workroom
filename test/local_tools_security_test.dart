import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mate_desktop/core/models/chat_models.dart';
import 'package:mate_desktop/features/automations/automation_models.dart';
import 'package:mate_desktop/features/local_tools/allowed_folders_service.dart';
import 'package:mate_desktop/features/local_tools/code_executor_service.dart';
import 'package:mate_desktop/features/local_tools/local_tools_limits.dart';
import 'package:mate_desktop/features/local_tools/local_tools_models.dart';
import 'package:path/path.dart' as p;

void main() {
  group('AllowedFoldersService security', () {
    late Directory tempRoot;
    late Directory allowedDir;
    late File allowedFile;
    late File outsideSecretFile;

    setUp(() {
      tempRoot = Directory.systemTemp.createTempSync('mate_sec_test_');
      allowedDir = Directory(p.join(tempRoot.path, 'allowed'))..createSync();
      allowedFile = File(p.join(allowedDir.path, 'notes.txt'))
        ..writeAsStringSync('hello mate');
      outsideSecretFile = File(p.join(tempRoot.path, 'secret.txt'))
        ..writeAsStringSync('TOP_SECRET');
    });

    tearDown(() {
      if (tempRoot.existsSync()) {
        tempRoot.deleteSync(recursive: true);
      }
    });

    test('allows reading and listing files inside an allowed folder', () async {
      final readRes = await AllowedFoldersService.executeFolderTool(
        toolName: AllowedFoldersService.readFileToolName,
        args: {'path': allowedFile.path},
        allowedRoots: [allowedDir.path],
      );
      expect(readRes['content'], 'hello mate');

      final listRes = await AllowedFoldersService.executeFolderTool(
        toolName: AllowedFoldersService.listDirToolName,
        args: {'path': allowedDir.path},
        allowedRoots: [allowedDir.path],
      );
      final entries = listRes['entries'] as List<dynamic>;
      expect(entries.length, 1);
      expect((entries.first as Map)['name'], 'notes.txt');

      // Empty args `{}` defaults to the single allowed folder
      final defaultListRes = await AllowedFoldersService.executeFolderTool(
        toolName: AllowedFoldersService.listDirToolName,
        args: const {},
        allowedRoots: [allowedDir.path],
      );
      expect((defaultListRes['entries'] as List).length, 1);
    });

    test('blocks .. path traversal escaping allowed folder', () async {
      final traversalPath = p.join(allowedDir.path, '..', 'secret.txt');
      expect(
        () => AllowedFoldersService.resolveAllowedPath(
          requestedPath: traversalPath,
          allowedRoots: [allowedDir.path],
        ),
        throwsA(isA<PathAccessDeniedException>()),
      );

      final res = await AllowedFoldersService.executeFolderTool(
        toolName: AllowedFoldersService.readFileToolName,
        args: {'path': traversalPath},
        allowedRoots: [allowedDir.path],
      );
      expect(res['error'], isNotNull);
      expect(res['content'], isNull);
    });

    test('blocks symlink inside allowed folder pointing outside', () async {
      final escapeLink = Link(p.join(allowedDir.path, 'escape_link.txt'))
        ..createSync(outsideSecretFile.path);

      expect(
        () => AllowedFoldersService.resolveAllowedPath(
          requestedPath: escapeLink.path,
          allowedRoots: [allowedDir.path],
        ),
        throwsA(isA<PathAccessDeniedException>()),
      );

      final res = await AllowedFoldersService.executeFolderTool(
        toolName: AllowedFoldersService.readFileToolName,
        args: {'path': escapeLink.path},
        allowedRoots: [allowedDir.path],
      );
      expect(res['error'], contains('Access denied'));
      expect(res['content'], isNull);
    });

    test('extracts text from DOCX, XLSX, and PPTX inside allowed folder',
        () async {
      // Minimal valid DOCX
      final docxArchive = Archive()
        ..addFile(
          ArchiveFile.string(
            'word/document.xml',
            '<w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main">'
            '<w:body><w:p><w:r><w:t>Quarterly Report</w:t></w:r></w:p></w:body></w:document>',
          ),
        );
      final docxFile = File(p.join(allowedDir.path, 'report.docx'))
        ..writeAsBytesSync(ZipEncoder().encode(docxArchive));

      final docxRes = await AllowedFoldersService.executeFolderTool(
        toolName: AllowedFoldersService.readFileToolName,
        args: {'path': docxFile.path},
        allowedRoots: [allowedDir.path],
      );
      expect(docxRes['format'], 'docx');
      expect(docxRes['content'], 'Quarterly Report');

      // Minimal valid XLSX
      final xlsxArchive = Archive()
        ..addFile(
          ArchiveFile.string(
            'xl/sharedStrings.xml',
            '<sst><si><t>Revenue</t></si></sst>',
          ),
        )
        ..addFile(
          ArchiveFile.string(
            'xl/worksheets/sheet1.xml',
            '<worksheet><sheetData><row><c t="s"><v>0</v></c><c><v>4200</v></c></row></sheetData></worksheet>',
          ),
        );
      final xlsxFile = File(p.join(allowedDir.path, 'metrics.xlsx'))
        ..writeAsBytesSync(ZipEncoder().encode(xlsxArchive));

      final xlsxRes = await AllowedFoldersService.executeFolderTool(
        toolName: AllowedFoldersService.readFileToolName,
        args: {'path': xlsxFile.path},
        allowedRoots: [allowedDir.path],
      );
      expect(xlsxRes['format'], 'xlsx');
      expect(xlsxRes['content'], contains('Revenue\t4200'));

      // Minimal valid PPTX
      final pptxArchive = Archive()
        ..addFile(
          ArchiveFile.string(
            'ppt/slides/slide1.xml',
            '<p:sld xmlns:p="http://schemas.openxmlformats.org/presentationml/2006/main" '
            'xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main">'
            '<a:t>MATE Desktop Roadmap</a:t></p:sld>',
          ),
        );
      final pptxFile = File(p.join(allowedDir.path, 'deck.pptx'))
        ..writeAsBytesSync(ZipEncoder().encode(pptxArchive));

      final pptxRes = await AllowedFoldersService.executeFolderTool(
        toolName: AllowedFoldersService.readFileToolName,
        args: {'path': pptxFile.path},
        allowedRoots: [allowedDir.path],
      );
      expect(pptxRes['format'], 'pptx');
      expect(pptxRes['content'], contains('MATE Desktop Roadmap'));
    });

    test('writes and round-trips PDF, DOCX, XLSX, PPTX, and blocks escape writes',
        () async {
      // 1. Write & verify PDF header (including Serbian Cyrillic & Latin + source_path conversion)
      final mdSource = File(p.join(allowedDir.path, 'birds.md'))
        ..writeAsStringSync('# Птице Србије\nŠćiban, Rajković, Društvo.');
      final pdfPath = p.join(allowedDir.path, 'summary.pdf');
      final pdfWrite = await AllowedFoldersService.executeFolderTool(
        toolName: AllowedFoldersService.writeFileToolName,
        args: {
          'path': pdfPath,
          'source_path': mdSource.path,
        },
        allowedRoots: [allowedDir.path],
      );
      expect(pdfWrite['status'], 'written');
      expect(pdfWrite['format'], 'pdf');
      final pdfBytes = File(pdfPath).readAsBytesSync();
      expect(utf8.decode(pdfBytes.sublist(0, 5)), '%PDF-');

      // 2. Write & round-trip DOCX
      final docxPath = p.join(allowedDir.path, 'notes.docx');
      final docxWrite = await AllowedFoldersService.executeFolderTool(
        toolName: AllowedFoldersService.writeFileToolName,
        args: {
          'path': docxPath,
          'title': 'Sprint Notes',
          'content': 'First paragraph\nSecond paragraph',
        },
        allowedRoots: [allowedDir.path],
      );
      expect(docxWrite['status'], 'written');
      final docxRead = await AllowedFoldersService.executeFolderTool(
        toolName: AllowedFoldersService.readFileToolName,
        args: {'path': docxPath},
        allowedRoots: [allowedDir.path],
      );
      expect(docxRead['content'], contains('Sprint Notes'));
      expect(docxRead['content'], contains('First paragraph'));

      // 3. Write & round-trip XLSX
      final xlsxPath = p.join(allowedDir.path, 'budget.xlsx');
      final xlsxWrite = await AllowedFoldersService.executeFolderTool(
        toolName: AllowedFoldersService.writeFileToolName,
        args: {
          'path': xlsxPath,
          'content': 'Item,Cost\nServer,150\nDomain,20',
        },
        allowedRoots: [allowedDir.path],
      );
      expect(xlsxWrite['status'], 'written');
      final xlsxRead = await AllowedFoldersService.executeFolderTool(
        toolName: AllowedFoldersService.readFileToolName,
        args: {'path': xlsxPath},
        allowedRoots: [allowedDir.path],
      );
      expect(xlsxRead['content'], contains('Server\t150'));

      // 4. Write & round-trip PPTX
      final pptxPath = p.join(allowedDir.path, 'pitch.pptx');
      final pptxWrite = await AllowedFoldersService.executeFolderTool(
        toolName: AllowedFoldersService.writeFileToolName,
        args: {
          'path': pptxPath,
          'content': 'Slide One Title\n---\nSlide Two Details',
        },
        allowedRoots: [allowedDir.path],
      );
      expect(pptxWrite['status'], 'written');
      final pptxRead = await AllowedFoldersService.executeFolderTool(
        toolName: AllowedFoldersService.readFileToolName,
        args: {'path': pptxPath},
        allowedRoots: [allowedDir.path],
      );
      expect(pptxRead['content'], contains('Slide One Title'));
      expect(pptxRead['content'], contains('Slide Two Details'));

      // 5. Block traversal write outside allowed folder
      final escapeWrite = await AllowedFoldersService.executeFolderTool(
        toolName: AllowedFoldersService.writeFileToolName,
        args: {
          'path': p.join(allowedDir.path, '..', 'pwned.txt'),
          'content': 'bad',
        },
        allowedRoots: [allowedDir.path],
      );
      expect(escapeWrite['error'], contains('Access denied'));
      expect(File(p.join(tempRoot.path, 'pwned.txt')).existsSync(), isFalse);

      // 6. Block write through symlink pointing outside allowed folder
      final escapeDirLink = Link(p.join(allowedDir.path, 'outside_dir'))
        ..createSync(tempRoot.path);
      final symlinkWrite = await AllowedFoldersService.executeFolderTool(
        toolName: AllowedFoldersService.writeFileToolName,
        args: {
          'path': p.join(escapeDirLink.path, 'pwned2.txt'),
          'content': 'bad',
        },
        allowedRoots: [allowedDir.path],
      );
      expect(symlinkWrite['error'], contains('Access denied'));
      expect(File(p.join(tempRoot.path, 'pwned2.txt')).existsSync(), isFalse);
    });
  });

  group('LocalToolsLimits contract enforcement', () {
    test('caps tool list at 64, deduplicates, and rejects invalid/oversized schemas',
        () {
      final candidates = <LocalToolDescriptor>[
        // Invalid names
        const LocalToolDescriptor(
          sourceLabel: 'test',
          declaration: ClientToolDeclaration(
            name: '123_starts_with_digit',
            description: 'invalid',
            parameters: {'type': 'object'},
          ),
        ),
        const LocalToolDescriptor(
          sourceLabel: 'test',
          declaration: ClientToolDeclaration(
            name: 'has space',
            description: 'invalid',
            parameters: {'type': 'object'},
          ),
        ),
        // Oversized schema (> 16 KB)
        LocalToolDescriptor(
          sourceLabel: 'test',
          declaration: ClientToolDeclaration(
            name: 'huge_schema_tool',
            description: 'x' * (17 * 1024),
            parameters: const {'type': 'object'},
          ),
        ),
        // Duplicate tool
        const LocalToolDescriptor(
          sourceLabel: 'test',
          declaration: ClientToolDeclaration(
            name: 'tool_0',
            description: 'first',
            parameters: {'type': 'object'},
          ),
        ),
        const LocalToolDescriptor(
          sourceLabel: 'test',
          declaration: ClientToolDeclaration(
            name: 'tool_0',
            description: 'duplicate',
            parameters: {'type': 'object'},
          ),
        ),
        // 70 more valid tools
        for (var i = 1; i <= 70; i++)
          LocalToolDescriptor(
            sourceLabel: 'test',
            declaration: ClientToolDeclaration(
              name: 'tool_$i',
              description: 'tool $i',
              parameters: const {'type': 'object'},
            ),
          ),
      ];

      final enforced = LocalToolsLimits.enforceToolListLimits(candidates);
      expect(enforced.length, 64);
      expect(enforced.any((t) => t.name == 'huge_schema_tool'), isFalse);
      expect(enforced.any((t) => t.name == '123_starts_with_digit'), isFalse);
      expect(enforced.where((t) => t.name == 'tool_0').length, 1);
    });

    test('caps tool result JSON at 256 KB', () {
      final huge = {'content': 'A' * (300 * 1024)};
      final enforced = LocalToolsLimits.enforceResultLimit(huge);
      expect(enforced['truncated'], isTrue);
      expect(
        utf8.encode(jsonEncode(enforced)).length,
        lessThanOrEqualTo(LocalToolsLimits.maxResultBytes),
      );
    });

    test('v1.3: parses claude_desktop_config.json with env and executes snippet',
        () async {
      const claudeJson = '''
{
  "mcpServers": {
    "github": {
      "command": "npx",
      "args": ["-y", "@modelcontextprotocol/server-github"],
      "env": {"GITHUB_PERSONAL_ACCESS_TOKEN": "ghp_test"}
    },
    "remote-docs": {
      "url": "https://docs.example.com/mcp"
    }
  }
}
''';
      final parsed = McpServerConfig.parseClaudeDesktopConfig(claudeJson);
      expect(parsed.length, 2);
      expect(parsed.first.name, 'github');
      expect(parsed.first.command, 'npx');
      expect(parsed.first.env['GITHUB_PERSONAL_ACCESS_TOKEN'], 'ghp_test');
      expect(parsed.last.isRemote, isTrue);
      expect(parsed.last.url, 'https://docs.example.com/mcp');

      final res = await CodeExecutorService.executeSnippet(
        language: 'bash',
        code: 'echo "hello_v13"',
        timeoutSeconds: 5,
      );
      expect(res.exitCode, 0);
      expect(res.stdout.trim(), 'hello_v13');
    });

    test('v1.5: ScheduledAutomation isDue, PowerShell runnable, and MCP catalog',
        () {
      expect(CodeExecutorService.isRunnableFile('/tmp/check.ps1'), isTrue);
      expect(McpServerPreset.categories.length, 4);
      expect(McpServerPreset.builtIn.length, greaterThanOrEqualTo(10));

      final intervalTask = ScheduledAutomation(
        id: 'a1',
        name: 'Web Monitor',
        agentName: 'mate_desktop_showcase',
        prompt: 'Check listings',
        scheduleType: AutomationScheduleType.interval,
        intervalMinutes: 240,
        lastRunAt: DateTime(2026, 12, 6, 8, 0),
      );
      expect(intervalTask.isDue(DateTime(2026, 12, 6, 11, 0)), isFalse);
      expect(intervalTask.isDue(DateTime(2026, 12, 6, 12, 1)), isTrue);

      final dailyTask = ScheduledAutomation(
        id: 'a2',
        name: 'Disk Check',
        agentName: 'mate_desktop_showcase',
        prompt: 'Check disk',
        scheduleType: AutomationScheduleType.daily,
        dailyHour: 8,
        dailyMinute: 30,
        lastRunAt: DateTime(2026, 12, 5, 8, 31),
      );
      expect(dailyTask.isDue(DateTime(2026, 12, 6, 8, 15)), isFalse);
      expect(dailyTask.isDue(DateTime(2026, 12, 6, 8, 30)), isTrue);
      expect(
        dailyTask
            .copyWith(lastRunAt: DateTime(2026, 12, 6, 8, 31))
            .isDue(DateTime(2026, 12, 6, 9, 0)),
        isFalse,
      );
    });
  });
}
