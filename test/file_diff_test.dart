import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mate_desktop/core/theme/mate_theme.dart';
import 'package:mate_desktop/features/chat/document_preview_panel.dart';
import 'package:mate_desktop/features/chat/file_diff_utils.dart';
import 'package:path/path.dart' as p;

void main() {
  tearDown(() {
    FileDiffStore.instance.clearAll();
  });

  group('LineDiffEngine', () {
    test('detects added, removed, and unchanged lines with line numbers', () {
      const oldText = 'line 1\nline 2\nline 3\nline 4';
      const newText = 'line 1\nline 2 updated\nline 3\nline 4\nline 5';

      final diff = LineDiffEngine.compute(oldText, newText);
      expect(diff.hasChanges, isTrue);
      expect(diff.addedCount, 2);
      expect(diff.removedCount, 1);

      final removed =
          diff.lines.where((l) => l.kind == DiffLineKind.removed).toList();
      final added =
          diff.lines.where((l) => l.kind == DiffLineKind.added).toList();
      expect(removed.single.text, 'line 2');
      expect(removed.single.oldLineNumber, 2);
      expect(added.map((l) => l.text), ['line 2 updated', 'line 5']);
    });

    test('returns no changes for identical texts', () {
      final diff = LineDiffEngine.compute('a\nb\nc', 'a\nb\nc');
      expect(diff.hasChanges, isFalse);
      expect(diff.addedCount, 0);
      expect(diff.removedCount, 0);
      expect(diff.lines.length, 3);
    });
  });

  group('FileDiffStore', () {
    test('preserves earliest baseline across multiple consecutive writes', () {
      FileDiffStore.instance.recordBeforeWrite(
        filePath: '/tmp/a.sh',
        existedBefore: true,
        originalContent: 'v1',
      );
      FileDiffStore.instance.recordBeforeWrite(
        filePath: '/tmp/a.sh',
        existedBefore: true,
        originalContent: 'v2',
      );
      expect(FileDiffStore.instance.getBaseline('/tmp/a.sh')?.originalContent, 'v1');
      FileDiffStore.instance.clear('/tmp/a.sh');
      expect(FileDiffStore.instance.getBaseline('/tmp/a.sh'), isNull);
    });
  });

  group('DocumentPreviewPanel diff and discard', () {
    testWidgets('shows Git-style diff and reverts file on Discard',
        (tester) async {
      final tmpDir = Directory.systemTemp.createTempSync('mate_diff_test_');
      addTearDown(() => tmpDir.deleteSync(recursive: true));

      final file = File(p.join(tmpDir.path, 'glasaj.sh'));
      const original = '#!/usr/bin/env bash\nsleep 10\necho "old"\n';
      const modified = '#!/usr/bin/env bash\nPAUZA=25\nsleep \$PAUZA\necho "new"\n';
      file.writeAsStringSync(modified);

      FileDiffStore.instance.recordBeforeWrite(
        filePath: file.path,
        existedBefore: true,
        originalContent: original,
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: MateTheme.dark(),
          home: Scaffold(
            body: DocumentPreviewPanel(
              width: 500,
              request: DocumentPreviewRequest(
                title: 'glasaj.sh',
                filePath: file.path,
                initialShowDiff: true,
              ),
              onClose: () {},
            ),
          ),
        ),
      );
      // Wait deterministically for async file load to complete on any OS.
      for (var i = 0; i < 40 && find.text('+3').evaluate().isEmpty; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 25)),
        );
        await tester.pump();
      }

      // Diff banner shows +3 -2 and Discard button.
      expect(find.text('+3'), findsOneWidget);
      expect(find.text('-2'), findsOneWidget);
      expect(find.text('Discard'), findsOneWidget);
      expect(find.text('Keep'), findsOneWidget);
      expect(find.text('echo "old"'), findsOneWidget);
      expect(find.text('echo "new"'), findsOneWidget);

      // Tap Discard -> wait deterministically for disk revert + baseline clear.
      await tester.tap(find.text('Discard'));
      await tester.pump();
      for (var i = 0;
          i < 40 && FileDiffStore.instance.getBaseline(file.path) != null;
          i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 25)),
        );
        await tester.pump();
      }
      await tester.pump();

      expect(file.readAsStringSync(), original);
      expect(FileDiffStore.instance.getBaseline(file.path), isNull);
      expect(find.text('Discard'), findsNothing);
    });
  });
}
