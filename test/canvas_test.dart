import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mate_desktop/core/theme/mate_theme.dart';
import 'package:mate_desktop/features/canvas/canvas_models.dart';
import 'package:mate_desktop/features/canvas/canvas_panel.dart';

void main() {
  group('CanvasDocument helpers', () {
    test('normalizeLanguage maps common aliases', () {
      expect(CanvasDocument.normalizeLanguage('htm'), 'html');
      expect(CanvasDocument.normalizeLanguage('md'), 'markdown');
      expect(CanvasDocument.normalizeLanguage('js'), 'javascript');
      expect(CanvasDocument.normalizeLanguage('py'), 'python');
      expect(CanvasDocument.normalizeLanguage('mmd'), 'mermaid');
      expect(CanvasDocument.normalizeLanguage('zsh'), 'bash');
    });

    test('supportsLivePreview identifies previewable languages', () {
      for (final lang in ['html', 'svg', 'mermaid', 'markdown', 'css', 'json']) {
        expect(CanvasDocument.supportsLivePreview(lang), isTrue);
      }
      expect(CanvasDocument.supportsLivePreview('python'), isFalse);
      expect(CanvasDocument.supportsLivePreview('dart'), isFalse);
    });

    test('buildPreviewHtml wraps svg, mermaid, css, and html fragments cleanly', () {
      final svgHtml = CanvasDocument.buildPreviewHtml(
        language: 'svg',
        content: '<svg><circle r="10"/></svg>',
        isDark: true,
      );
      expect(svgHtml, contains('<svg><circle r="10"/></svg>'));
      expect(svgHtml, contains('#0d1117'));

      final mermaidHtml = CanvasDocument.buildPreviewHtml(
        language: 'mermaid',
        content: 'graph TD; A-->B;',
        isDark: false,
      );
      expect(mermaidHtml, contains('mermaid'));
      expect(mermaidHtml, contains('graph TD; A--&gt;B;'));

      final cssHtml = CanvasDocument.buildPreviewHtml(
        language: 'css',
        content: '.primary { background: red; }',
        isDark: true,
      );
      expect(cssHtml, contains('.primary { background: red; }'));
      expect(cssHtml, contains('CSS Live Preview'));
    });
  });

  group('CanvasPanel widget', () {
    testWidgets('renders Markdown in Split mode, switches modes, and sends to chat',
        (tester) async {
      String? sentSnippet;
      await tester.pumpWidget(
        MaterialApp(
          theme: MateTheme.dark(),
          home: Scaffold(
            body: CanvasPanel(
              width: 720,
              document: const CanvasDocument(
                title: 'notes.md',
                language: 'markdown',
                content: '# Hello Canvas\n\nLive preview works.',
              ),
              onSendToChat: (s) => sentSnippet = s,
              onClose: () {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('notes.md'), findsOneWidget);
      expect(find.text('Code'), findsOneWidget);
      expect(find.text('Split'), findsOneWidget);
      expect(find.text('Preview'), findsOneWidget);
      expect(find.text('Hello Canvas'), findsOneWidget);

      // Switch to Preview mode
      await tester.tap(find.text('Preview'));
      await tester.pumpAndSettle();
      expect(find.text('Hello Canvas'), findsOneWidget);

      // Send to chat
      await tester.tap(find.byTooltip('Send updated code to chat'));
      await tester.pumpAndSettle();
      expect(sentSnippet, contains('```markdown'));
      expect(sentSnippet, contains('# Hello Canvas'));
    });

    testWidgets('renders JSON live validation banner', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: MateTheme.light(),
          home: Scaffold(
            body: CanvasPanel(
              width: 700,
              document: const CanvasDocument(
                title: 'config.json',
                language: 'json',
                content: '{"version": "1.6.0", "canvas": true}',
              ),
              onSendToChat: (_) {},
              onClose: () {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Valid JSON'), findsOneWidget);
    });
  });
}
