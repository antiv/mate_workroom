import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mate_desktop/core/models/chat_models.dart';
import 'package:mate_desktop/core/theme/mate_theme.dart';
import 'package:mate_desktop/features/chat/context_inspector_models.dart';
import 'package:mate_desktop/features/chat/context_inspector_panel.dart';

void main() {
  group('ChatEvent parsing for context metadata', () {
    test('parses usageMetadata, thought parts, inlineData, and compaction', () {
      final event = ChatEvent.fromJson({
        'id': 'ev-1',
        'invocationId': 'inv-1',
        'modelVersion': 'gemini-2.5-pro',
        'author': 'assistant',
        'content': {
          'role': 'model',
          'parts': [
            {'text': 'Reasoning step...', 'thought': true},
            {'text': 'Final answer.'},
            {
              'inlineData': {
                'mimeType': 'image/png',
                'data': 'AAAA' * 100,
              },
            },
          ],
        },
        'usageMetadata': {
          'promptTokenCount': 64000,
          'candidatesTokenCount': 1200,
          'thoughtsTokenCount': 400,
          'cachedContentTokenCount': 16000,
          'totalTokenCount': 65600,
        },
        'actions': {
          'compaction': {
            'startTimestamp': 100.0,
            'endTimestamp': 200.0,
            'compactedContent': {
              'role': 'model',
              'parts': [
                {'text': 'Summary of earlier turns.'},
              ],
            },
          },
        },
      });

      expect(event.text, 'Final answer.');
      expect(event.thoughtText, 'Reasoning step...');
      expect(event.inlineDataCount, 1);
      expect(event.inlineDataBytes, 300);
      expect(event.modelVersion, 'gemini-2.5-pro');
      expect(event.usageMetadata, isNotNull);
      expect(event.usageMetadata!.promptTokenCount, 64000);
      expect(event.usageMetadata!.cachedContentTokenCount, 16000);
      expect(event.compaction, isNotNull);
      expect(event.compaction!.compactedText, 'Summary of earlier turns.');
    });
  });

  group('ContextInspectorAnalyzer', () {
    test('resolves known model context windows with provider prefixes', () {
      expect(
        ContextInspectorAnalyzer.resolveContextWindow('vertex_ai/gemini-2.5-pro'),
        (1048576, false),
      );
      expect(
        ContextInspectorAnalyzer.resolveContextWindow('anthropic/claude-sonnet-4'),
        (200000, false),
      );
      expect(
        ContextInspectorAnalyzer.resolveContextWindow('openai/gpt-4o'),
        (128000, false),
      );
      expect(
        ContextInspectorAnalyzer.resolveContextWindow('custom-unknown-model'),
        (128000, true),
      );
    });

    test('computes breakdown, compaction checkpoint, cache hit, and turns', () {
      final events = [
        ChatEvent(
          id: '1',
          role: 'user',
          author: 'user',
          text: 'Old message before compaction ' * 40,
        ),
        ChatEvent(
          id: '2',
          role: 'model',
          author: 'agent',
          modelVersion: 'openai/gpt-4o',
          text: 'Old response',
          usageMetadata: const EventUsageMetadata(
            promptTokenCount: 31000,
            candidatesTokenCount: 500,
          ),
        ),
        ChatEvent(
          id: '3',
          role: 'model',
          author: 'agent',
          compaction: EventCompactionData(
            compactedText: 'Compacted checkpoint summary ' * 200,
          ),
        ),
        ChatEvent(
          id: '4',
          role: 'model',
          author: 'agent',
          functionCalls: [
            FunctionCallPart(
              id: 'fc-1',
              name: 'local_read_file',
              args: {'path': '/tmp/app.dart'},
            ),
            FunctionCallPart(
              id: 'fc-2',
              name: 'local_run_command',
              args: {'command': 'flutter test'},
            ),
          ],
          functionResponses: [
            FunctionResponsePart(
              id: 'fc-1',
              name: 'local_read_file',
              response: {'content': 'class Foo {} ' * 300},
            ),
            FunctionResponsePart(
              id: 'fc-2',
              name: 'local_run_command',
              response: {'stdout': 'All tests passed! ' * 150},
            ),
          ],
          thoughtText: 'Let me check the test output carefully.',
          text: 'Tests are passing.',
          usageMetadata: const EventUsageMetadata(
            promptTokenCount: 64000,
            candidatesTokenCount: 300,
            cachedContentTokenCount: 16000,
          ),
        ),
      ];

      final clientTools = [
        const ClientToolDeclaration(
          name: 'local_read_file',
          description: 'Read a file from allowed folders',
          parameters: {'type': 'object'},
        ),
        const ClientToolDeclaration(
          name: 'mcp_github__list_issues',
          description: 'List GitHub issues',
          parameters: {'type': 'object'},
        ),
      ];

      final snap = ContextInspectorAnalyzer.analyze(
        events: events,
        clientTools: clientTools,
      );

      expect(snap.usedTokens, 64000);
      expect(snap.contextWindow, 128000);
      expect(snap.isContextWindowEstimated, isFalse);
      expect(snap.hasProviderUsage, isTrue);
      expect(snap.usedRatio, closeTo(0.5, 0.001));
      expect(snap.compactThresholdTokens, 102400);
      expect(snap.tokensRemainingBeforeCompact, 38400);
      expect(snap.compactionCount, 1);
      expect(snap.cacheHitRate, closeTo(0.25, 0.001));
      expect(snap.turns.length, 2);
      expect(snap.turns.last.wasCompacted, isTrue);

      final categories = snap.allSlices.map((s) => s.category).toSet();
      expect(categories, contains(ContextCategory.checkpoint));
      expect(categories, contains(ContextCategory.files));
      expect(categories, contains(ContextCategory.shell));
      expect(categories, contains(ContextCategory.clientTools));
      expect(categories, contains(ContextCategory.localMcp));
      expect(categories, contains(ContextCategory.serverSetup));
    });

    test('formats compact tokens cleanly', () {
      expect(formatCompactTokens(434), '434');
      expect(formatCompactTokens(2500), '2.5k');
      expect(formatCompactTokens(64000), '64k');
      expect(formatCompactTokens(1048576), '1.0M');
    });
  });

  group('ContextInspectorPanel widget', () {
    testWidgets('renders summary, treemap, turns chart, and raw JSON toggle',
        (tester) async {
      final snap = ContextInspectorAnalyzer.analyze(
        events: [
          ChatEvent(
            id: 'u1',
            role: 'user',
            author: 'user',
            text: 'Inspect project tests',
          ),
          ChatEvent(
            id: 'm1',
            role: 'model',
            author: 'agent',
            modelVersion: 'openai/gpt-4o',
            functionResponses: [
              FunctionResponsePart(
                id: 'f1',
                name: 'local_read_file',
                response: {'content': 'void main() {} ' * 200},
              ),
            ],
            text: 'Here is the test coverage analysis.',
            usageMetadata: const EventUsageMetadata(
              promptTokenCount: 64000,
              cachedContentTokenCount: 6400,
            ),
          ),
        ],
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: MateTheme.dark(),
          home: Scaffold(
            body: Row(
              children: [
                ContextInspectorPanel(
                  snapshot: snap,
                  onClose: () {},
                ),
              ],
            ),
          ),
        ),
      );

      expect(find.text('Context'), findsOneWidget);
      expect(find.text('50%'), findsOneWidget);
      expect(find.textContaining('Cache hit 10.00%'), findsOneWidget);
      expect(find.textContaining('left before compact'), findsOneWidget);
      expect(find.text('Context used'), findsOneWidget);
      expect(find.text('Session'), findsOneWidget);

      // Toggle to Raw JSON view.
      await tester.tap(find.text('Raw'));
      await tester.pumpAndSettle();
      expect(find.text('Visual'), findsOneWidget);
      expect(find.textContaining('"used_tokens": 64000'), findsOneWidget);
    });
  });
}
