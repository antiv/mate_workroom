import 'dart:convert';
import 'dart:math' as math;

import '../../core/models/chat_models.dart';
import '../../core/models/server_models.dart';

/// High-level categories shown in the Context Inspector treemap and breakdown.
enum ContextCategory {
  checkpoint,
  files,
  shell,
  tools,
  messages,
  thinking,
  attachments,
  systemPrompt,
  serverToolCatalog,
  serverMcp,
  skills,
  memories,
  projectRules,
  clientTools,
  localMcp,
  serverSetup,
}

extension ContextCategoryInfo on ContextCategory {
  String get label => switch (this) {
        ContextCategory.checkpoint => 'Checkpoint',
        ContextCategory.files => 'Files',
        ContextCategory.shell => 'Shell & code',
        ContextCategory.tools => 'Tool calls',
        ContextCategory.messages => 'Messages',
        ContextCategory.thinking => 'Thinking',
        ContextCategory.attachments => 'Attachments',
        ContextCategory.systemPrompt => 'System',
        ContextCategory.serverToolCatalog => 'Tool catalog',
        ContextCategory.serverMcp => 'MCP tools',
        ContextCategory.skills => 'Skills',
        ContextCategory.memories => 'Memories',
        ContextCategory.projectRules => 'Project rules (AGENTS.md)',
        ContextCategory.clientTools => 'Client tools',
        ContextCategory.localMcp => 'Local MCP',
        ContextCategory.serverSetup => 'System & server setup',
      };

  bool get isSetupCategory => switch (this) {
        ContextCategory.systemPrompt ||
        ContextCategory.serverToolCatalog ||
        ContextCategory.serverMcp ||
        ContextCategory.skills ||
        ContextCategory.memories ||
        ContextCategory.projectRules ||
        ContextCategory.clientTools ||
        ContextCategory.localMcp ||
        ContextCategory.serverSetup =>
          true,
        _ => false,
      };
}

class ContextCategorySlice {
  const ContextCategorySlice({
    required this.category,
    required this.tokens,
    required this.shareOfUsed,
    this.itemCount = 0,
  });

  final ContextCategory category;
  final int tokens;

  /// Share of total used context tokens (0.0 .. 1.0).
  final double shareOfUsed;
  final int itemCount;
}

class ContextTurnPoint {
  const ContextTurnPoint({
    required this.turnNumber,
    required this.totalTokens,
    required this.addedTokens,
    required this.cachedTokens,
    required this.dominantCategory,
    this.wasCompacted = false,
  });

  final int turnNumber;
  final int totalTokens;
  final int addedTokens;
  final int cachedTokens;
  final ContextCategory dominantCategory;
  final bool wasCompacted;
}

/// Complete snapshot rendered by the Context Inspector panel & header ring.
class SessionContextSnapshot {
  const SessionContextSnapshot({
    required this.usedTokens,
    required this.contextWindow,
    required this.isContextWindowEstimated,
    required this.hasProviderUsage,
    required this.hasServerContext,
    required this.compactThresholdTokens,
    required this.isCompactThresholdEstimated,
    required this.compactionEnabled,
    required this.compactionCount,
    required this.turnsSinceLastCompaction,
    required this.cacheHitRate,
    required this.cachedTokens,
    required this.scaleDriftPercent,
    required this.sessionSlices,
    required this.setupSlices,
    required this.turns,
    this.modelName,
    this.compactionMode,
    this.compactionIntervalTurns,
    this.compactionOverlapSize,
    this.compactionSummarizerModel,
    this.cacheConfig,
  });

  final int usedTokens;
  final int contextWindow;
  final bool isContextWindowEstimated;
  final bool hasProviderUsage;
  final bool hasServerContext;

  /// Token count at which compaction is expected/configured to trigger,
  /// or `null` when compaction is invocation-based or disabled by the server.
  final int? compactThresholdTokens;
  final bool isCompactThresholdEstimated;
  final bool compactionEnabled;
  final String? compactionMode; // 'invocations' | 'tokens' | null
  final int compactionCount;
  final int turnsSinceLastCompaction;
  final int? compactionIntervalTurns;
  final int? compactionOverlapSize;
  final String? compactionSummarizerModel;
  final AgentCacheConfig? cacheConfig;

  /// Cache hit ratio in 0.0 .. 1.0 (from latest provider `usageMetadata`).
  final double cacheHitRate;
  final int cachedTokens;

  /// Signed percentage difference between raw client estimate and provider
  /// prompt total (e.g. -11 means "scaled down 11%", +8 means "scaled up 8%").
  final int? scaleDriftPercent;

  final List<ContextCategorySlice> sessionSlices;
  final List<ContextCategorySlice> setupSlices;
  final List<ContextTurnPoint> turns;
  final String? modelName;

  double get usedRatio =>
      contextWindow > 0 ? (usedTokens / contextWindow).clamp(0.0, 1.0) : 0.0;

  double? get compactThresholdRatio =>
      (compactThresholdTokens != null && contextWindow > 0)
          ? (compactThresholdTokens! / contextWindow).clamp(0.0, 1.0)
          : null;

  int get tokensRemainingBeforeCompact => compactThresholdTokens != null
      ? math.max(0, compactThresholdTokens! - usedTokens)
      : tokensRemainingInWindow;

  int? get invocationsRemainingBeforeCompact =>
      (compactionEnabled && compactionIntervalTurns != null)
          ? math.max(0, compactionIntervalTurns! - turnsSinceLastCompaction)
          : null;

  int get tokensRemainingInWindow => math.max(0, contextWindow - usedTokens);

  int get sessionTotalTokens =>
      sessionSlices.fold<int>(0, (sum, s) => sum + s.tokens);

  int get setupTotalTokens =>
      setupSlices.fold<int>(0, (sum, s) => sum + s.tokens);

  List<ContextCategorySlice> get allSlices {
    final merged = [...sessionSlices, ...setupSlices]
      ..sort((a, b) => b.tokens.compareTo(a.tokens));
    return merged;
  }

  int get peakAddedTokens {
    if (turns.isEmpty) return 0;
    final candidates = turns.length > 1 ? turns.skip(1) : turns;
    return candidates.fold<int>(
      0,
      (best, t) => t.addedTokens > best ? t.addedTokens : best,
    );
  }

  bool get isEmpty => usedTokens == 0 && turns.isEmpty;

  Map<String, dynamic> toRawJson() => {
        'model': modelName,
        'server_context_available': hasServerContext,
        'used_tokens': usedTokens,
        'context_window': contextWindow,
        'context_window_estimated': isContextWindowEstimated,
        'provider_usage_available': hasProviderUsage,
        'used_percent': double.parse((usedRatio * 100).toStringAsFixed(1)),
        'compaction': {
          'enabled': compactionEnabled,
          if (compactionMode != null) 'mode': compactionMode,
          if (compactionIntervalTurns != null)
            'interval': compactionIntervalTurns,
          if (compactionOverlapSize != null)
            'overlap_size': compactionOverlapSize,
          if (compactionSummarizerModel != null)
            'summarizer_model': compactionSummarizerModel,
          if (compactThresholdTokens != null)
            'token_threshold': compactThresholdTokens,
          'token_threshold_estimated': isCompactThresholdEstimated,
          'turns_since_last_compaction': turnsSinceLastCompaction,
          if (invocationsRemainingBeforeCompact != null)
            'invocations_remaining': invocationsRemainingBeforeCompact,
          'compaction_count': compactionCount,
        },
        if (cacheConfig != null)
          'cache_config': {
            'enabled': cacheConfig!.enabled,
            if (cacheConfig!.minTokens != null)
              'min_tokens': cacheConfig!.minTokens,
            if (cacheConfig!.ttlSeconds != null)
              'ttl_seconds': cacheConfig!.ttlSeconds,
            if (cacheConfig!.cacheIntervals != null)
              'cache_intervals': cacheConfig!.cacheIntervals,
          },
        'cache_hit_percent': double.parse((cacheHitRate * 100).toStringAsFixed(2)),
        'cached_tokens': cachedTokens,
        if (scaleDriftPercent != null) 'scale_drift_percent': scaleDriftPercent,
        'session': {
          'total_tokens': sessionTotalTokens,
          'categories': [
            for (final s in sessionSlices)
              {
                'category': s.category.name,
                'label': s.category.label,
                'tokens': s.tokens,
                'percent': double.parse((s.shareOfUsed * 100).toStringAsFixed(1)),
                'items': s.itemCount,
              },
          ],
        },
        'setup': {
          'total_tokens': setupTotalTokens,
          'categories': [
            for (final s in setupSlices)
              {
                'category': s.category.name,
                'label': s.category.label,
                'tokens': s.tokens,
                'percent': double.parse((s.shareOfUsed * 100).toStringAsFixed(1)),
                'items': s.itemCount,
              },
          ],
        },
        'turns': [
          for (final t in turns)
            {
              'turn': t.turnNumber,
              'total_tokens': t.totalTokens,
              'added_tokens': t.addedTokens,
              'cached_tokens': t.cachedTokens,
              'dominant_category': t.dominantCategory.name,
              if (t.wasCompacted) 'compacted': true,
            },
        ],
      };
}

class ContextInspectorAnalyzer {
  static const int defaultContextWindow = 128000;
  static const double defaultCompactThresholdRatio = 0.80;

  /// Resolves the known input context window for [modelName], returning
  /// `(tokens, isEstimated)`.
  static (int, bool) resolveContextWindow(String? modelName) {
    if (modelName == null || modelName.trim().isEmpty) {
      return (defaultContextWindow, true);
    }
    var m = modelName.trim().toLowerCase();
    // Strip provider prefixes like "openai/", "vertex_ai/", "anthropic/".
    if (m.contains('/')) {
      m = m.split('/').last;
    }

    if (m.contains('gemini-2.5') ||
        m.contains('gemini-2.0') ||
        m.contains('gemini-1.5') ||
        m.contains('gemini-3') ||
        m.contains('gemini-pro') ||
        m.contains('gemini-flash')) {
      return (1048576, false);
    }
    if (m.contains('claude-')) {
      return (200000, false);
    }
    if (m.contains('gpt-4.1')) {
      return (1047576, false);
    }
    if (m.contains('gpt-5') ||
        m.startsWith('o1') ||
        m.startsWith('o3') ||
        m.startsWith('o4')) {
      return (200000, false);
    }
    if (m.contains('gpt-4o') ||
        m.contains('gpt-4-turbo') ||
        m.contains('gpt-4-0125') ||
        m.contains('gpt-4-1106')) {
      return (128000, false);
    }
    if (m.contains('deepseek') ||
        m.contains('qwen') ||
        m.contains('llama-3.1') ||
        m.contains('llama-3.2') ||
        m.contains('llama-3.3') ||
        m.contains('llama-4') ||
        m.contains('mistral-large')) {
      return (131072, false);
    }
    return (defaultContextWindow, true);
  }

  /// Lightweight token estimator (~4 chars per token for mixed prose/code).
  static int estimateTextTokens(String text) {
    if (text.isEmpty) return 0;
    return math.max(1, (text.length / 4.0).ceil());
  }

  static int estimateJsonTokens(Object? value) {
    if (value == null) return 0;
    try {
      return estimateTextTokens(jsonEncode(value));
    } catch (_) {
      return estimateTextTokens(value.toString());
    }
  }

  static ContextCategory classifyTool(String toolName) {
    final name = toolName.toLowerCase();
    if (name.contains('file') ||
        name.contains('read') ||
        name.contains('write') ||
        name.contains('edit') ||
        name.contains('glob') ||
        name.contains('grep') ||
        name.contains('dir') ||
        name.contains('folder') ||
        name.contains('path') ||
        name.contains('document')) {
      return ContextCategory.files;
    }
    if (name.contains('shell') ||
        name.contains('bash') ||
        name.contains('command') ||
        name.contains('terminal') ||
        name.contains('exec') ||
        name.contains('code') ||
        name.contains('python') ||
        name.contains('script')) {
      return ContextCategory.shell;
    }
    return ContextCategory.tools;
  }

  /// Builds a [SessionContextSnapshot] from the active session's [events],
  /// optional [clientTools] declarations, detected [modelName], and optional
  /// [serverContext] from `GET /api/client/context?agent=<name>`.
  static SessionContextSnapshot analyze({
    required List<ChatEvent> events,
    List<ClientToolDeclaration> clientTools = const [],
    String? modelName,
    AgentContextInfo? serverContext,
    int projectRulesTokens = 0,
  }) {
    // Resolve model name: server context -> latest event -> fallback.
    String? effectiveModel =
        (serverContext?.model != null && serverContext!.model!.isNotEmpty)
            ? serverContext.model
            : null;
    if (effectiveModel == null) {
      for (final ev in events.reversed) {
        if (ev.modelVersion != null && ev.modelVersion!.isNotEmpty) {
          effectiveModel = ev.modelVersion;
          break;
        }
      }
    }
    effectiveModel ??= modelName;

    final hasServerWindow =
        serverContext?.contextWindow != null && serverContext!.contextWindow! > 0;
    final (resolvedWindow, windowEstimated) = hasServerWindow
        ? (serverContext.contextWindow!, false)
        : resolveContextWindow(effectiveModel);

    // Compaction configuration.
    final bool compactionEnabled;
    final String? compactionMode;
    final int? compactionIntervalTurns;
    final int? compactionOverlapSize;
    final String? compactionSummarizerModel;
    final int? compactThreshold;
    final bool compactEstimated;

    if (serverContext != null) {
      final comp = serverContext.compaction;
      compactionEnabled = comp.enabled;
      compactionMode = comp.mode;
      compactionIntervalTurns = comp.enabled ? comp.interval : null;
      compactionOverlapSize = comp.enabled ? comp.overlapSize : null;
      compactionSummarizerModel = comp.enabled ? comp.summarizerModel : null;
      compactThreshold = comp.enabled ? comp.tokenThreshold : null;
      compactEstimated = false;
    } else {
      compactionEnabled = true;
      compactionMode = 'tokens';
      compactionIntervalTurns = null;
      compactionOverlapSize = null;
      compactionSummarizerModel = null;
      compactThreshold = (resolvedWindow * defaultCompactThresholdRatio).round();
      compactEstimated = true;
    }

    // 1. Estimate local client tool declarations (built-in vs local MCP).
    var rawClientToolsTokens = 0;
    var clientToolsCount = 0;
    var rawLocalMcpTokens = 0;
    var localMcpCount = 0;
    for (final tool in clientTools) {
      final est = estimateJsonTokens(tool.toJson());
      if (tool.name.startsWith('mcp_') || tool.name.contains('__')) {
        rawLocalMcpTokens += est;
        localMcpCount++;
      } else {
        rawClientToolsTokens += est;
        clientToolsCount++;
      }
    }

    // 2. Locate compaction checkpoints.
    var compactionCount = 0;
    var lastCompactionIndex = -1;
    for (var i = 0; i < events.length; i++) {
      if (events[i].compaction != null) {
        compactionCount++;
        lastCompactionIndex = i;
      }
    }

    // 3. Walk events to collect per-turn history and active category estimates.
    final rawTotals = <ContextCategory, int>{};
    final itemCounts = <ContextCategory, int>{};
    void addRaw(ContextCategory cat, int tokens, {int count = 1}) {
      if (tokens <= 0) return;
      rawTotals[cat] = (rawTotals[cat] ?? 0) + tokens;
      itemCounts[cat] = (itemCounts[cat] ?? 0) + count;
    }

    // Track provider usage across turns.
    int? latestPromptTokens;
    int latestCachedTokens = 0;
    int? firstPromptTokens;
    var rawSessionAtFirstPrompt = 0;

    final turns = <ContextTurnPoint>[];
    var runningEst = rawClientToolsTokens + rawLocalMcpTokens;
    var prevTurnTotal = 0;
    var turnNumber = 0;
    var userTurnsSinceLastCompaction = 0;
    final distinctInvocationsAfterCompaction = <String>{};
    var currentTurnCategoryDeltas = <ContextCategory, int>{};
    var currentTurnHadCompaction = false;

    void bumpTurnDelta(ContextCategory cat, int tokens) {
      if (tokens <= 0) return;
      currentTurnCategoryDeltas[cat] =
          (currentTurnCategoryDeltas[cat] ?? 0) + tokens;
    }

    ContextCategory dominantForCurrentTurn() {
      if (currentTurnCategoryDeltas.isEmpty) return ContextCategory.messages;
      ContextCategory best = ContextCategory.messages;
      var bestVal = -1;
      currentTurnCategoryDeltas.forEach((k, v) {
        if (v > bestVal) {
          bestVal = v;
          best = k;
        }
      });
      return best;
    }

    for (var i = 0; i < events.length; i++) {
      final ev = events[i];
      final isActive = i >= lastCompactionIndex;
      final isUser = ev.role == 'user' || ev.author == 'user';

      if (ev.compaction != null) {
        currentTurnHadCompaction = true;
        final compTokens = estimateTextTokens(ev.compaction!.compactedText);
        if (i == lastCompactionIndex) {
          addRaw(ContextCategory.checkpoint, compTokens);
        }
        // Compaction replaces prior session history with the summary.
        runningEst = rawClientToolsTokens + rawLocalMcpTokens + compTokens;
        bumpTurnDelta(ContextCategory.checkpoint, compTokens);
      }

      var evTokens = 0;
      if (ev.text.isNotEmpty) {
        final t = estimateTextTokens(ev.text);
        evTokens += t;
        bumpTurnDelta(ContextCategory.messages, t);
        if (isActive) addRaw(ContextCategory.messages, t);
      }
      if (ev.thoughtText.isNotEmpty) {
        final t = estimateTextTokens(ev.thoughtText);
        evTokens += t;
        bumpTurnDelta(ContextCategory.thinking, t);
        if (isActive) addRaw(ContextCategory.thinking, t);
      }
      if (ev.inlineDataCount > 0) {
        final t = math.max(
          ev.inlineDataCount * 258,
          (ev.inlineDataBytes / 6.0).ceil().clamp(0, 12000),
        );
        evTokens += t;
        bumpTurnDelta(ContextCategory.attachments, t);
        if (isActive) {
          addRaw(ContextCategory.attachments, t, count: ev.inlineDataCount);
        }
      }
      for (final fc in ev.functionCalls) {
        final cat = classifyTool(fc.name);
        final t = estimateTextTokens(fc.name) + estimateJsonTokens(fc.args) + 8;
        evTokens += t;
        bumpTurnDelta(cat, t);
        if (isActive) addRaw(cat, t);
      }
      for (final fr in ev.functionResponses) {
        final cat = classifyTool(fr.name);
        final t =
            estimateTextTokens(fr.name) + estimateJsonTokens(fr.response) + 8;
        evTokens += t;
        bumpTurnDelta(cat, t);
        if (isActive) addRaw(cat, t);
      }

      runningEst += evTokens;

      if (i > lastCompactionIndex) {
        if (ev.invocationId != null && ev.invocationId!.isNotEmpty) {
          distinctInvocationsAfterCompaction.add(ev.invocationId!);
        }
        if (isUser && ev.text.isNotEmpty) {
          userTurnsSinceLastCompaction++;
        }
      }

      final usage = ev.usageMetadata;
      if (usage != null && usage.promptTokenCount > 0) {
        if (firstPromptTokens == null) {
          firstPromptTokens = usage.promptTokenCount;
          rawSessionAtFirstPrompt = runningEst;
        }
        latestPromptTokens = usage.promptTokenCount;
        latestCachedTokens = usage.cachedContentTokenCount;

        turnNumber++;
        final total = usage.promptTokenCount;
        final added = turnNumber == 1
            ? total
            : math.max(0, total - prevTurnTotal);
        turns.add(
          ContextTurnPoint(
            turnNumber: turnNumber,
            totalTokens: total,
            addedTokens: added,
            cachedTokens: usage.cachedContentTokenCount,
            dominantCategory: dominantForCurrentTurn(),
            wasCompacted: currentTurnHadCompaction,
          ),
        );
        prevTurnTotal = total;
        currentTurnCategoryDeltas = <ContextCategory, int>{};
        currentTurnHadCompaction = false;
      } else if (!isUser &&
          ev.text.isNotEmpty &&
          firstPromptTokens == null &&
          ev.functionCalls.isEmpty) {
        turnNumber++;
        final total = runningEst;
        final added = turnNumber == 1
            ? total
            : math.max(0, total - prevTurnTotal);
        turns.add(
          ContextTurnPoint(
            turnNumber: turnNumber,
            totalTokens: total,
            addedTokens: added,
            cachedTokens: 0,
            dominantCategory: dominantForCurrentTurn(),
            wasCompacted: currentTurnHadCompaction,
          ),
        );
        prevTurnTotal = total;
        currentTurnCategoryDeltas = <ContextCategory, int>{};
        currentTurnHadCompaction = false;
      }
    }

    final turnsSinceLastCompaction =
        distinctInvocationsAfterCompaction.isNotEmpty
            ? distinctInvocationsAfterCompaction.length
            : userTurnsSinceLastCompaction;

    // 4. Add setup categories (local + server-reported breakdown).
    if (rawClientToolsTokens > 0) {
      addRaw(
        ContextCategory.clientTools,
        rawClientToolsTokens,
        count: clientToolsCount,
      );
    }
    if (rawLocalMcpTokens > 0) {
      addRaw(
        ContextCategory.localMcp,
        rawLocalMcpTokens,
        count: localMcpCount,
      );
    }
    if (projectRulesTokens > 0) {
      addRaw(ContextCategory.projectRules, projectRulesTokens);
    }

    final sb = serverContext?.setupBreakdown;
    if (sb != null && sb.hasAny) {
      if ((sb.systemPromptTokens ?? 0) > 0) {
        addRaw(ContextCategory.systemPrompt, sb.systemPromptTokens!);
      }
      if ((sb.serverToolCatalogTokens ?? 0) > 0) {
        addRaw(ContextCategory.serverToolCatalog, sb.serverToolCatalogTokens!);
      }
      if ((sb.serverMcpTokens ?? 0) > 0) {
        addRaw(ContextCategory.serverMcp, sb.serverMcpTokens!);
      }
      if ((sb.skillsTokens ?? 0) > 0) {
        addRaw(ContextCategory.skills, sb.skillsTokens!);
      }
      if ((sb.memoriesTokens ?? 0) > 0) {
        addRaw(ContextCategory.memories, sb.memoriesTokens!);
      }
    } else if (firstPromptTokens != null) {
      final inferredOverhead =
          math.max(0, firstPromptTokens - rawSessionAtFirstPrompt);
      if (inferredOverhead > 0) {
        addRaw(ContextCategory.serverSetup, inferredOverhead);
      }
    }

    final rawSum = rawTotals.values.fold<int>(0, (s, v) => s + v);
    final hasProviderUsage = latestPromptTokens != null && latestPromptTokens > 0;
    final usedTokens = hasProviderUsage ? latestPromptTokens : rawSum;

    // Scale breakdown slices so they match the provider prompt total
    // (mirroring OpenCode's cross-model tokenizer drift scaling).
    double scale = 1.0;
    int? scaleDriftPercent;
    if (hasProviderUsage && rawSum > 0) {
      scale = latestPromptTokens / rawSum;
      final drift = ((scale - 1.0) * 100).round();
      if (drift.abs() >= 2) {
        scaleDriftPercent = drift;
      }
    }

    final sessionSlices = <ContextCategorySlice>[];
    final setupSlices = <ContextCategorySlice>[];

    for (final entry in rawTotals.entries) {
      final scaled = (entry.value * scale).round();
      if (scaled <= 0) continue;
      final slice = ContextCategorySlice(
        category: entry.key,
        tokens: scaled,
        shareOfUsed:
            usedTokens > 0 ? (scaled / usedTokens).clamp(0.0, 1.0) : 0.0,
        itemCount: itemCounts[entry.key] ?? 0,
      );
      if (entry.key.isSetupCategory) {
        setupSlices.add(slice);
      } else {
        sessionSlices.add(slice);
      }
    }

    sessionSlices.sort((a, b) => b.tokens.compareTo(a.tokens));
    setupSlices.sort((a, b) => b.tokens.compareTo(a.tokens));

    final cacheHitRate = (hasProviderUsage && latestPromptTokens > 0)
        ? (latestCachedTokens / latestPromptTokens).clamp(0.0, 1.0)
        : 0.0;

    return SessionContextSnapshot(
      usedTokens: usedTokens,
      contextWindow: resolvedWindow,
      isContextWindowEstimated: windowEstimated,
      hasProviderUsage: hasProviderUsage,
      hasServerContext: serverContext != null,
      compactThresholdTokens: compactThreshold,
      isCompactThresholdEstimated: compactEstimated,
      compactionEnabled: compactionEnabled,
      compactionMode: compactionMode,
      compactionCount: compactionCount,
      turnsSinceLastCompaction: turnsSinceLastCompaction,
      compactionIntervalTurns: compactionIntervalTurns,
      compactionOverlapSize: compactionOverlapSize,
      compactionSummarizerModel: compactionSummarizerModel,
      cacheConfig: serverContext?.cache,
      cacheHitRate: cacheHitRate,
      cachedTokens: latestCachedTokens,
      scaleDriftPercent: scaleDriftPercent,
      sessionSlices: sessionSlices,
      setupSlices: setupSlices,
      turns: turns,
      modelName: effectiveModel,
    );
  }
}

/// Formats token counts compactly (e.g. `64k`, `1.2M`, `434`).
String formatCompactTokens(int tokens) {
  if (tokens >= 1000000) {
    final m = tokens / 1000000.0;
    return m >= 10 ? '${m.round()}M' : '${m.toStringAsFixed(1)}M';
  }
  if (tokens >= 10000) {
    return '${(tokens / 1000.0).round()}k';
  }
  if (tokens >= 1000) {
    final k = tokens / 1000.0;
    final s = k.toStringAsFixed(1);
    return s.endsWith('.0') ? '${k.round()}k' : '${s}k';
  }
  return '$tokens';
}
