import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme/mate_theme.dart';
import 'context_inspector_models.dart';

/// Compact circular ring + token count button shown in the chat top bar.
class ContextRingButton extends StatelessWidget {
  const ContextRingButton({
    super.key,
    required this.snapshot,
    required this.isActive,
    required this.onPressed,
  });

  final SessionContextSnapshot snapshot;
  final bool isActive;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final mate = context.mate;
    final theme = Theme.of(context);
    final pct = (snapshot.usedRatio * 100).round();
    final ringColor = _ringColorForRatio(snapshot.usedRatio, mate);
    final String compactPart;
    if (!snapshot.compactionEnabled) {
      compactPart = 'Auto-compact off';
    } else if (snapshot.invocationsRemainingBeforeCompact != null) {
      final left = snapshot.invocationsRemainingBeforeCompact!;
      compactPart = left == 0
          ? 'Compact due next turn'
          : '$left ${left == 1 ? 'turn' : 'turns'} before compact';
    } else {
      final remaining =
          formatCompactTokens(snapshot.tokensRemainingBeforeCompact);
      final estPrefix = snapshot.isCompactThresholdEstimated ? '~' : '';
      compactPart = '$estPrefix$remaining before compact';
    }
    final tooltip = snapshot.isEmpty
        ? 'Context Inspector (no messages yet)'
        : 'Context: ${formatCompactTokens(snapshot.usedTokens)} / '
            '${formatCompactTokens(snapshot.contextWindow)} ($pct%)'
            ' · $compactPart';

    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: onPressed,
        borderRadius: BorderRadius.circular(8),
        child: Container(
          height: 30,
          padding: const EdgeInsets.symmetric(horizontal: 8),
          decoration: BoxDecoration(
            color: isActive ? mate.accentSoft : Colors.transparent,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(
              color: isActive ? mate.accent.withValues(alpha: 0.45) : mate.border,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(
                width: 15,
                height: 15,
                child: CustomPaint(
                  painter: _ContextRingPainter(
                    ratio: snapshot.usedRatio,
                    color: ringColor,
                    trackColor: mate.borderStrong.withValues(alpha: 0.55),
                    strokeWidth: 2.2,
                  ),
                ),
              ),
              const SizedBox(width: 6),
              Text(
                snapshot.usedTokens > 0
                    ? formatCompactTokens(snapshot.usedTokens)
                    : '0',
                style: theme.textTheme.labelSmall?.copyWith(
                  fontWeight: FontWeight.w600,
                  fontFeatures: const [FontFeature.tabularFigures()],
                  color: isActive ? mate.accent : mate.textSecondary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

Color _ringColorForRatio(double ratio, MateColors mate) {
  if (ratio >= 0.9) return mate.danger;
  if (ratio >= 0.75) return const Color(0xFFE5A43B);
  return mate.accent;
}

class _ContextRingPainter extends CustomPainter {
  const _ContextRingPainter({
    required this.ratio,
    required this.color,
    required this.trackColor,
    required this.strokeWidth,
  });

  final double ratio;
  final Color color;
  final Color trackColor;
  final double strokeWidth;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = (math.min(size.width, size.height) - strokeWidth) / 2;
    final trackPaint = Paint()
      ..color = trackColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth;
    canvas.drawCircle(center, radius, trackPaint);

    if (ratio > 0) {
      final arcPaint = Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = strokeWidth
        ..strokeCap = StrokeCap.round;
      final sweep = math.max(0.08, ratio.clamp(0.0, 1.0)) * 2 * math.pi;
      canvas.drawArc(
        Rect.fromCircle(center: center, radius: radius),
        -math.pi / 2,
        sweep,
        false,
        arcPaint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _ContextRingPainter oldDelegate) {
    return oldDelegate.ratio != ratio ||
        oldDelegate.color != color ||
        oldDelegate.trackColor != trackColor;
  }
}

enum _ChartMode { added, total, cache }

/// Right-side Context Inspector panel inspired by OpenCode's Context view.
class ContextInspectorPanel extends StatefulWidget {
  const ContextInspectorPanel({
    super.key,
    required this.snapshot,
    required this.onClose,
    this.width = 430,
  });

  final SessionContextSnapshot snapshot;
  final VoidCallback onClose;
  final double width;

  @override
  State<ContextInspectorPanel> createState() => _ContextInspectorPanelState();
}

class _ContextInspectorPanelState extends State<ContextInspectorPanel> {
  _ChartMode _chartMode = _ChartMode.added;
  bool _showRaw = false;

  Color _colorForCategory(ContextCategory category, bool isDark) {
    return switch (category) {
      ContextCategory.checkpoint =>
        isDark ? const Color(0xFF8FB4C9) : const Color(0xFF4F7B94),
      ContextCategory.files =>
        isDark ? const Color(0xFF6A8CF5) : const Color(0xFF3E63DD),
      ContextCategory.shell =>
        isDark ? const Color(0xFF5AC576) : const Color(0xFF2E9E52),
      ContextCategory.tools =>
        isDark ? const Color(0xFFA78BFA) : const Color(0xFF7C3AED),
      ContextCategory.messages =>
        isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B),
      ContextCategory.thinking =>
        isDark ? const Color(0xFFE5A43B) : const Color(0xFFD97706),
      ContextCategory.attachments =>
        isDark ? const Color(0xFFEC7FA9) : const Color(0xFFDB2777),
      ContextCategory.systemPrompt =>
        isDark ? const Color(0xFFCBD5E1) : const Color(0xFF475569),
      ContextCategory.serverToolCatalog =>
        isDark ? const Color(0xFF818CF8) : const Color(0xFF4F46E5),
      ContextCategory.serverMcp =>
        isDark ? const Color(0xFFF472B6) : const Color(0xFFBE185D),
      ContextCategory.skills =>
        isDark ? const Color(0xFF2DD4BF) : const Color(0xFF0D9488),
      ContextCategory.memories =>
        isDark ? const Color(0xFFFBBF24) : const Color(0xFFB45309),
      ContextCategory.projectRules =>
        isDark ? const Color(0xFFA3E635) : const Color(0xFF4D7C0F),
      ContextCategory.clientTools =>
        isDark ? const Color(0xFF38BDF8) : const Color(0xFF0284C7),
      ContextCategory.localMcp =>
        isDark ? const Color(0xFFFB923C) : const Color(0xFFEA580C),
      ContextCategory.serverSetup =>
        isDark ? const Color(0xFFC084FC) : const Color(0xFF9333EA),
    };
  }

  IconData _iconForCategory(ContextCategory category) {
    return switch (category) {
      ContextCategory.checkpoint => Icons.inventory_2_outlined,
      ContextCategory.files => Icons.description_outlined,
      ContextCategory.shell => Icons.terminal_rounded,
      ContextCategory.tools => Icons.build_outlined,
      ContextCategory.messages => Icons.chat_bubble_outline_rounded,
      ContextCategory.thinking => Icons.psychology_outlined,
      ContextCategory.attachments => Icons.attach_file_rounded,
      ContextCategory.systemPrompt => Icons.tune_rounded,
      ContextCategory.serverToolCatalog => Icons.view_list_rounded,
      ContextCategory.serverMcp => Icons.hub_outlined,
      ContextCategory.skills => Icons.auto_stories_outlined,
      ContextCategory.memories => Icons.bookmark_border_rounded,
      ContextCategory.projectRules => Icons.rule_folder_outlined,
      ContextCategory.clientTools => Icons.laptop_mac_rounded,
      ContextCategory.localMcp => Icons.extension_outlined,
      ContextCategory.serverSetup => Icons.dns_outlined,
    };
  }

  String _formatPercent(double ratio) {
    final pct = ratio * 100;
    if (pct > 0 && pct < 0.1) return '<0.1%';
    if (pct < 10) return '${pct.toStringAsFixed(1)}%';
    return '${pct.round()}%';
  }

  void _copyRawJson() {
    final formatted =
        const JsonEncoder.withIndent('  ').convert(widget.snapshot.toRawJson());
    Clipboard.setData(ClipboardData(text: formatted));
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Context breakdown JSON copied to clipboard'),
        duration: Duration(seconds: 2),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final mate = context.mate;
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final snap = widget.snapshot;

    return SizedBox(
      width: widget.width,
      child: Container(
        decoration: BoxDecoration(
          color: mate.bgPage,
          border: Border(left: BorderSide(color: mate.border)),
        ),
        child: Column(
          children: [
            _buildHeader(context, mate, theme, snap),
            Expanded(
              child: snap.isEmpty
                  ? _buildEmptyState(mate, theme)
                  : _showRaw
                      ? _buildRawView(mate, theme, snap)
                      : ListView(
                          padding: const EdgeInsets.fromLTRB(16, 14, 16, 20),
                          children: [
                            _buildTopSummary(mate, theme, isDark, snap),
                            const SizedBox(height: 10),
                            _buildSegmentedBar(mate, isDark, snap),
                            const SizedBox(height: 10),
                            _buildCompactStatusRow(mate, theme, snap),
                            const SizedBox(height: 16),
                            _buildTreemapSection(mate, theme, isDark, snap),
                            if (snap.turns.isNotEmpty) ...[
                              const SizedBox(height: 18),
                              _buildTurnsChartSection(mate, theme, isDark, snap),
                            ],
                            if (snap.sessionSlices.isNotEmpty) ...[
                              const SizedBox(height: 18),
                              _buildBreakdownSection(
                                title: 'Session',
                                totalTokens: snap.sessionTotalTokens,
                                slices: snap.sessionSlices,
                                mate: mate,
                                theme: theme,
                                isDark: isDark,
                              ),
                            ],
                            if (snap.setupSlices.isNotEmpty) ...[
                              const SizedBox(height: 18),
                              _buildBreakdownSection(
                                title: 'Setup & rules',
                                totalTokens: snap.setupTotalTokens,
                                slices: snap.setupSlices,
                                mate: mate,
                                theme: theme,
                                isDark: isDark,
                              ),
                            ],
                          ],
                        ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildHeader(
    BuildContext context,
    MateColors mate,
    ThemeData theme,
    SessionContextSnapshot snap,
  ) {
    return Container(
      height: 54,
      padding: const EdgeInsets.symmetric(horizontal: 14),
      decoration: BoxDecoration(
        color: mate.bgSurface,
        border: Border(bottom: BorderSide(color: mate.border)),
      ),
      child: Row(
        children: [
          SizedBox(
            width: 16,
            height: 16,
            child: CustomPaint(
              painter: _ContextRingPainter(
                ratio: snap.usedRatio,
                color: _ringColorForRatio(snap.usedRatio, mate),
                trackColor: mate.borderStrong.withValues(alpha: 0.6),
                strokeWidth: 2.2,
              ),
            ),
          ),
          const SizedBox(width: 8),
          Text(
            'Context',
            style: theme.textTheme.titleSmall?.copyWith(
              fontWeight: FontWeight.w700,
              color: mate.textPrimary,
            ),
          ),
          if (snap.modelName != null && snap.modelName!.isNotEmpty) ...[
            const SizedBox(width: 8),
            Expanded(
              child: Align(
                alignment: Alignment.centerLeft,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  decoration: BoxDecoration(
                    color: mate.bgSurface2,
                    borderRadius: BorderRadius.circular(5),
                    border: Border.all(color: mate.border),
                  ),
                  child: Text(
                    snap.modelName!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelSmall?.copyWith(
                      fontSize: 10,
                      color: mate.textSecondary,
                    ),
                  ),
                ),
              ),
            ),
          ] else
            const Spacer(),
          TextButton(
            onPressed: snap.isEmpty
                ? null
                : () => setState(() => _showRaw = !_showRaw),
            style: TextButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              minimumSize: Size.zero,
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            child: Text(
              _showRaw ? 'Visual' : 'Raw',
              style: theme.textTheme.labelSmall?.copyWith(
                color: _showRaw ? mate.accent : mate.textSecondary,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          if (!snap.isEmpty)
            IconButton(
              tooltip: 'Copy raw JSON',
              iconSize: 16,
              constraints: const BoxConstraints.tightFor(width: 30, height: 30),
              padding: EdgeInsets.zero,
              icon: Icon(Icons.copy_rounded, color: mate.textSecondary),
              onPressed: _copyRawJson,
            ),
          IconButton(
            tooltip: 'Close context panel',
            iconSize: 18,
            constraints: const BoxConstraints.tightFor(width: 30, height: 30),
            padding: EdgeInsets.zero,
            icon: const Icon(Icons.close_rounded),
            onPressed: widget.onClose,
          ),
        ],
      ),
    );
  }

  Widget _buildEmptyState(MateColors mate, ThemeData theme) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.donut_large_rounded, size: 36, color: mate.textTertiary),
            const SizedBox(height: 10),
            Text(
              'No context yet',
              style: theme.textTheme.titleSmall?.copyWith(
                color: mate.textPrimary,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              'Send a message or open a session to inspect token usage, remaining budget before compaction, and content breakdown.',
              textAlign: TextAlign.center,
              style: theme.textTheme.bodySmall?.copyWith(
                color: mate.textSecondary,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildRawView(
    MateColors mate,
    ThemeData theme,
    SessionContextSnapshot snap,
  ) {
    final pretty =
        const JsonEncoder.withIndent('  ').convert(snap.toRawJson());
    return SingleChildScrollView(
      padding: const EdgeInsets.all(14),
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: mate.bgSurface,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: mate.border),
        ),
        child: SelectableText(
          pretty,
          style: TextStyle(
            fontFamily: 'monospace',
            fontSize: 11.5,
            height: 1.45,
            color: mate.textPrimary,
          ),
        ),
      ),
    );
  }

  Widget _buildTopSummary(
    MateColors mate,
    ThemeData theme,
    bool isDark,
    SessionContextSnapshot snap,
  ) {
    final pct = (snap.usedRatio * 100).round();
    final cachePct = (snap.cacheHitRate * 100).toStringAsFixed(2);
    final windowLabel = formatCompactTokens(snap.contextWindow);
    final usedLabel = formatCompactTokens(snap.usedTokens);
    final cacheColor = snap.cacheHitRate > 0
        ? (isDark ? const Color(0xFFE5B567) : const Color(0xFFB45309))
        : mate.textSecondary;

    return Wrap(
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 8,
      runSpacing: 4,
      children: [
        Text(
          '$pct%',
          style: theme.textTheme.titleMedium?.copyWith(
            fontWeight: FontWeight.w700,
            color: mate.textPrimary,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
        Text(
          '·',
          style: TextStyle(color: mate.textTertiary),
        ),
        Text(
          '${snap.hasProviderUsage ? '' : '~'}$usedLabel / '
          '${snap.isContextWindowEstimated ? '~' : ''}$windowLabel',
          style: theme.textTheme.bodyMedium?.copyWith(
            color: mate.textSecondary,
            fontWeight: FontWeight.w500,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
        Text(
          '·',
          style: TextStyle(color: mate.textTertiary),
        ),
        Text(
          'Cache hit $cachePct%',
          style: theme.textTheme.bodySmall?.copyWith(
            color: cacheColor,
            fontWeight: FontWeight.w600,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      ],
    );
  }

  Widget _buildSegmentedBar(
    MateColors mate,
    bool isDark,
    SessionContextSnapshot snap,
  ) {
    final slices = snap.allSlices;
    return LayoutBuilder(
      builder: (context, constraints) {
        final totalWidth = constraints.maxWidth;
        final thresholdRatio = snap.compactThresholdRatio;
        final tickX = thresholdRatio != null
            ? (totalWidth * thresholdRatio)
                .clamp(4.0, math.max(4.0, totalWidth - 4.0))
            : null;

        return SizedBox(
          height: 14,
          child: Stack(
            alignment: Alignment.centerLeft,
            children: [
              // Track
              Container(
                height: 6,
                width: totalWidth,
                decoration: BoxDecoration(
                  color: mate.bgSurface2,
                  borderRadius: BorderRadius.circular(4),
                ),
              ),
              // Colored segments proportional to contextWindow
              ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: Row(
                  children: [
                    for (final s in slices)
                      if (snap.contextWindow > 0 && s.tokens > 0)
                        Container(
                          height: 6,
                          width: (totalWidth * (s.tokens / snap.contextWindow))
                              .clamp(1.5, totalWidth),
                          color: _colorForCategory(s.category, isDark),
                        ),
                  ],
                ),
              ),
              // Compact threshold tick mark (token-based or estimated)
              if (tickX != null && snap.compactThresholdTokens != null)
                Positioned(
                  left: tickX - 1,
                  top: 1,
                  bottom: 1,
                  child: Tooltip(
                    message:
                        'Compact threshold: ${snap.isCompactThresholdEstimated ? '~' : ''}'
                        '${formatCompactTokens(snap.compactThresholdTokens!)} '
                        '(${(thresholdRatio! * 100).round()}%)',
                    child: Container(
                      width: 2,
                      decoration: BoxDecoration(
                        color: mate.textSecondary,
                        borderRadius: BorderRadius.circular(1),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildCompactStatusRow(
    MateColors mate,
    ThemeData theme,
    SessionContextSnapshot snap,
  ) {
    final remainingTokens = snap.tokensRemainingBeforeCompact;
    final invLeft = snap.invocationsRemainingBeforeCompact;
    final overThreshold = snap.compactionEnabled &&
        ((invLeft != null && invLeft == 0 && snap.turnsSinceLastCompaction > 0) ||
            (snap.compactThresholdTokens != null &&
                remainingTokens == 0 &&
                snap.usedTokens > 0));
    final estPrefix = snap.isCompactThresholdEstimated ? '~' : '';

    final String primaryText;
    if (!snap.compactionEnabled) {
      primaryText =
          'Auto-compact off · ${formatCompactTokens(snap.tokensRemainingInWindow)} left in window';
    } else if (invLeft != null && snap.compactionIntervalTurns != null) {
      final overlap = snap.compactionOverlapSize;
      final meta = overlap != null
          ? 'every ${snap.compactionIntervalTurns} · overlap $overlap'
          : 'every ${snap.compactionIntervalTurns}';
      primaryText = invLeft == 0 && snap.turnsSinceLastCompaction > 0
          ? 'Compact due on next turn ($meta)'
          : '$invLeft ${invLeft == 1 ? 'turn' : 'turns'} left before compact ($meta)';
    } else if (overThreshold) {
      primaryText = 'Compact threshold reached';
    } else {
      final ratioPct = snap.compactThresholdRatio != null
          ? (snap.compactThresholdRatio! * 100).round()
          : 80;
      primaryText =
          '$estPrefix${formatCompactTokens(remainingTokens)} left before compact'
          '${snap.isCompactThresholdEstimated ? ' (est. $ratioPct%)' : ''}';
    }

    final cache = snap.cacheConfig;
    final summarizer = snap.compactionSummarizerModel;
    final tooltipText = [
      if (summarizer != null && summarizer.isNotEmpty)
        'Summarizer: $summarizer',
      if (cache != null && cache.enabled)
        'Context cache: min ${formatCompactTokens(cache.minTokens ?? 0)}'
            '${cache.ttlSeconds != null ? ' · TTL ${cache.ttlSeconds}s' : ''}',
    ].join('\n');

    final card = Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
      decoration: BoxDecoration(
        color: overThreshold
            ? mate.dangerSoft.withValues(alpha: 0.5)
            : mate.bgSurface,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
          color: overThreshold ? mate.danger.withValues(alpha: 0.4) : mate.border,
        ),
      ),
      child: Row(
        children: [
          Icon(
            !snap.compactionEnabled
                ? Icons.all_inclusive_rounded
                : overThreshold
                    ? Icons.compress_rounded
                    : Icons.hourglass_bottom_rounded,
            size: 14,
            color: overThreshold ? mate.danger : mate.textSecondary,
          ),
          const SizedBox(width: 7),
          Expanded(
            child: Text(
              primaryText,
              style: theme.textTheme.labelSmall?.copyWith(
                color: overThreshold ? mate.danger : mate.textPrimary,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          if (snap.compactionCount > 0)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              decoration: BoxDecoration(
                color: mate.accentSoft,
                borderRadius: BorderRadius.circular(5),
              ),
              child: Text(
                'Compacted ${snap.compactionCount}×',
                style: theme.textTheme.labelSmall?.copyWith(
                  fontSize: 10,
                  color: mate.accent,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
        ],
      ),
    );

    if (tooltipText.isEmpty) return card;
    return Tooltip(message: tooltipText, child: card);
  }

  Widget _buildTreemapSection(
    MateColors mate,
    ThemeData theme,
    bool isDark,
    SessionContextSnapshot snap,
  ) {
    final slices = snap.allSlices;
    if (slices.isEmpty) return const SizedBox.shrink();

    // Split top 3 major slices horizontally and stack remaining visible slices (>= 2%) on right.
    final primary = slices.take(3).toList(growable: false);
    final overflow = slices
        .skip(3)
        .where((s) => s.shareOfUsed >= 0.02)
        .toList(growable: false);
    final overflowTokens = overflow.fold<int>(0, (s, e) => s + e.tokens);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Context used',
          style: theme.textTheme.labelMedium?.copyWith(
            color: mate.textSecondary,
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 8),
        Container(
          height: 112,
          padding: const EdgeInsets.all(4),
          decoration: BoxDecoration(
            color: mate.bgSurface,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: mate.border),
          ),
          child: Row(
            children: [
              for (var i = 0; i < primary.length; i++) ...[
                if (i > 0) const SizedBox(width: 4),
                Expanded(
                  flex: math.max(10, (primary[i].shareOfUsed * 100).round()),
                  child: _buildTreemapTile(
                    slice: primary[i],
                    mate: mate,
                    theme: theme,
                    isDark: isDark,
                  ),
                ),
              ],
              if (overflow.isNotEmpty && overflowTokens > 0) ...[
                const SizedBox(width: 4),
                Expanded(
                  flex: math.max(
                    12,
                    ((overflowTokens / math.max(1, snap.usedTokens)) * 100)
                        .round(),
                  ),
                  child: Column(
                    children: [
                      for (var i = 0; i < math.min(2, overflow.length); i++) ...[
                        if (i > 0) const SizedBox(height: 4),
                        Expanded(
                          flex: math.max(
                            25,
                            (overflow[i].shareOfUsed * 100).round(),
                          ),
                          child: _buildTreemapTile(
                            slice: overflow[i],
                            mate: mate,
                            theme: theme,
                            isDark: isDark,
                            compact: overflow.length > 1,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 6),
        if (snap.scaleDriftPercent != null)
          Text(
            'Breakdown scaled ${snap.scaleDriftPercent! < 0 ? 'down' : 'up'} '
            '${snap.scaleDriftPercent!.abs()}% to match provider prompt total '
            '(cross-model tokenizer drift).',
            style: theme.textTheme.labelSmall?.copyWith(
              fontSize: 10.5,
              color: mate.textTertiary,
            ),
          )
        else if (!snap.hasProviderUsage)
          Text(
            'Client-side token estimate (~4 chars/token). Exact counts appear when the server emits usageMetadata.',
            style: theme.textTheme.labelSmall?.copyWith(
              fontSize: 10.5,
              color: mate.textTertiary,
            ),
          ),
      ],
    );
  }

  Widget _buildTreemapTile({
    required ContextCategorySlice slice,
    required MateColors mate,
    required ThemeData theme,
    required bool isDark,
    bool compact = false,
  }) {
    final accent = _colorForCategory(slice.category, isDark);
    final pctLabel = _formatPercent(slice.shareOfUsed);
    final tokLabel = formatCompactTokens(slice.tokens);

    return Tooltip(
      message: '${slice.category.label}: $tokLabel tokens ($pctLabel)',
      child: LayoutBuilder(
        builder: (context, constraints) {
          final isNarrow = compact || constraints.maxWidth < 74;
          final isTiny = constraints.maxWidth < 40;
          return Container(
            width: double.infinity,
            padding: EdgeInsets.all(isNarrow ? 4 : 8),
            decoration: BoxDecoration(
              color: accent.withValues(alpha: isDark ? 0.16 : 0.12),
              borderRadius: BorderRadius.circular(7),
              border: Border.all(
                color: accent.withValues(alpha: isDark ? 0.35 : 0.3),
              ),
            ),
            child: isTiny
                ? Center(
                    child: Icon(
                      _iconForCategory(slice.category),
                      size: 13,
                      color: accent,
                    ),
                  )
                : isNarrow
                    ? Center(
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                _iconForCategory(slice.category),
                                size: 13,
                                color: accent,
                              ),
                              const SizedBox(height: 2),
                              Text(
                                pctLabel,
                                maxLines: 1,
                                style: theme.textTheme.labelSmall?.copyWith(
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w700,
                                  color: mate.textPrimary,
                                ),
                              ),
                            ],
                          ),
                        ),
                      )
                    : Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Row(
                            children: [
                              Icon(
                                _iconForCategory(slice.category),
                                size: 13,
                                color: accent,
                              ),
                              const SizedBox(width: 5),
                              Expanded(
                                child: Text(
                                  slice.category.label,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.labelSmall?.copyWith(
                                    color: mate.textPrimary,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          FittedBox(
                            fit: BoxFit.scaleDown,
                            alignment: Alignment.centerLeft,
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.end,
                              children: [
                                Text(
                                  pctLabel,
                                  style: theme.textTheme.titleSmall?.copyWith(
                                    fontWeight: FontWeight.w700,
                                    color: mate.textPrimary,
                                    fontFeatures: const [
                                      FontFeature.tabularFigures(),
                                    ],
                                  ),
                                ),
                                const SizedBox(width: 5),
                                Text(
                                  tokLabel,
                                  style: theme.textTheme.labelSmall?.copyWith(
                                    color: mate.textSecondary,
                                    fontFeatures: const [
                                      FontFeature.tabularFigures(),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
          );
        },
      ),
    );
  }

  Widget _buildTurnsChartSection(
    MateColors mate,
    ThemeData theme,
    bool isDark,
    SessionContextSnapshot snap,
  ) {
    final turns = snap.turns;
    final values = [
      for (final t in turns)
        switch (_chartMode) {
          _ChartMode.added => t.addedTokens,
          _ChartMode.total => t.totalTokens,
          _ChartMode.cache => t.cachedTokens,
        },
    ];
    final maxVal = values.fold<int>(1, (best, v) => v > best ? v : best);
    final first = turns.first;
    final last = turns.last;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Text(
              switch (_chartMode) {
                _ChartMode.added => 'Added over time',
                _ChartMode.total => 'Total over time',
                _ChartMode.cache => 'Cached over time',
              },
              style: theme.textTheme.labelMedium?.copyWith(
                color: mate.textSecondary,
                fontWeight: FontWeight.w600,
              ),
            ),
            const Spacer(),
            for (final mode in _ChartMode.values) ...[
              InkWell(
                onTap: () => setState(() => _chartMode = mode),
                borderRadius: BorderRadius.circular(5),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  child: Text(
                    switch (mode) {
                      _ChartMode.added => 'Added',
                      _ChartMode.total => 'Total',
                      _ChartMode.cache => 'Cache',
                    },
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: _chartMode == mode
                          ? mate.textPrimary
                          : mate.textTertiary,
                      fontWeight: _chartMode == mode
                          ? FontWeight.w700
                          : FontWeight.w500,
                    ),
                  ),
                ),
              ),
            ],
          ],
        ),
        const SizedBox(height: 8),
        Container(
          height: 76,
          padding: const EdgeInsets.fromLTRB(6, 10, 6, 4),
          decoration: BoxDecoration(
            color: mate.bgSurface,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: mate.border),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              for (var i = 0; i < turns.length; i++)
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 1.5),
                    child: Tooltip(
                      message: 'Turn #${turns[i].turnNumber}: '
                          '+${formatCompactTokens(turns[i].addedTokens)} added · '
                          '${formatCompactTokens(turns[i].totalTokens)} total'
                          '${turns[i].cachedTokens > 0 ? ' · ${formatCompactTokens(turns[i].cachedTokens)} cached' : ''}'
                          '${turns[i].wasCompacted ? ' · compacted' : ''}',
                      child: FractionallySizedBox(
                        alignment: Alignment.bottomCenter,
                        heightFactor: (values[i] / maxVal).clamp(0.08, 1.0),
                        child: Container(
                          decoration: BoxDecoration(
                            color: _chartMode == _ChartMode.cache
                                ? (isDark
                                    ? const Color(0xFFE5B567)
                                    : const Color(0xFFD97706))
                                : _colorForCategory(
                                    turns[i].dominantCategory,
                                    isDark,
                                  ),
                            borderRadius: const BorderRadius.vertical(
                              top: Radius.circular(2.5),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 5),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              '#${first.turnNumber} · ${formatCompactTokens(first.totalTokens)}',
              style: theme.textTheme.labelSmall?.copyWith(
                fontSize: 10.5,
                color: mate.textTertiary,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
            if (snap.peakAddedTokens > 0)
              Text(
                'peak +${formatCompactTokens(snap.peakAddedTokens)}',
                style: theme.textTheme.labelSmall?.copyWith(
                  fontSize: 10.5,
                  color: mate.textTertiary,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            Text(
              '#${last.turnNumber} · ${formatCompactTokens(last.totalTokens)}',
              style: theme.textTheme.labelSmall?.copyWith(
                fontSize: 10.5,
                color: mate.textTertiary,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildBreakdownSection({
    required String title,
    required int totalTokens,
    required List<ContextCategorySlice> slices,
    required MateColors mate,
    required ThemeData theme,
    required bool isDark,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Text(
              title,
              style: theme.textTheme.labelMedium?.copyWith(
                color: mate.textSecondary,
                fontWeight: FontWeight.w600,
              ),
            ),
            const Spacer(),
            Text(
              formatCompactTokens(totalTokens),
              style: theme.textTheme.labelSmall?.copyWith(
                color: mate.textSecondary,
                fontWeight: FontWeight.w600,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Container(
          decoration: BoxDecoration(
            color: mate.bgSurface,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: mate.border),
          ),
          child: Column(
            children: [
              for (var i = 0; i < slices.length; i++) ...[
                if (i > 0) Divider(height: 1, color: mate.border),
                _buildBreakdownRow(
                  slice: slices[i],
                  mate: mate,
                  theme: theme,
                  isDark: isDark,
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildBreakdownRow({
    required ContextCategorySlice slice,
    required MateColors mate,
    required ThemeData theme,
    required bool isDark,
  }) {
    final color = _colorForCategory(slice.category, isDark);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
      child: Row(
        children: [
          Icon(_iconForCategory(slice.category), size: 15, color: color),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              slice.category.label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall?.copyWith(
                color: mate.textPrimary,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
          const SizedBox(width: 8),
          SizedBox(
            width: 72,
            height: 4,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(2),
              child: LinearProgressIndicator(
                value: slice.shareOfUsed.clamp(0.0, 1.0),
                backgroundColor: mate.bgSurface2,
                valueColor: AlwaysStoppedAnimation<Color>(color),
              ),
            ),
          ),
          const SizedBox(width: 10),
          SizedBox(
            width: 44,
            child: Text(
              formatCompactTokens(slice.tokens),
              textAlign: TextAlign.right,
              style: theme.textTheme.labelSmall?.copyWith(
                color: mate.textPrimary,
                fontWeight: FontWeight.w600,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
          const SizedBox(width: 6),
          SizedBox(
            width: 40,
            child: Text(
              _formatPercent(slice.shareOfUsed),
              textAlign: TextAlign.right,
              style: theme.textTheme.labelSmall?.copyWith(
                color: mate.textTertiary,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
