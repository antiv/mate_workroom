import 'dart:math' as math;

import 'package:flutter/foundation.dart';

enum DiffLineKind { equal, added, removed }

class DiffLine {
  const DiffLine({
    required this.kind,
    required this.text,
    this.oldLineNumber,
    this.newLineNumber,
  });

  final DiffLineKind kind;
  final String text;
  final int? oldLineNumber;
  final int? newLineNumber;
}

class FileDiffResult {
  const FileDiffResult({
    required this.lines,
    required this.addedCount,
    required this.removedCount,
  });

  final List<DiffLine> lines;
  final int addedCount;
  final int removedCount;

  bool get hasChanges => addedCount > 0 || removedCount > 0;
}

/// Pure-Dart Git-style line diff using common prefix/suffix trimming + LCS.
class LineDiffEngine {
  static const int _maxLcsMatrixCells = 250000;

  static List<String> _splitLines(String text) {
    if (text.isEmpty) return const [];
    final normalized = text.replaceAll('\r\n', '\n');
    return normalized.split('\n');
  }

  static FileDiffResult compute(String oldText, String newText) {
    final oldLines = _splitLines(oldText);
    final newLines = _splitLines(newText);

    if (oldLines.isEmpty && newLines.isEmpty) {
      return const FileDiffResult(lines: [], addedCount: 0, removedCount: 0);
    }

    // 1. Trim common prefix.
    var prefix = 0;
    final minLen = math.min(oldLines.length, newLines.length);
    while (prefix < minLen && oldLines[prefix] == newLines[prefix]) {
      prefix++;
    }

    // 2. Trim common suffix.
    var oldEnd = oldLines.length;
    var newEnd = newLines.length;
    while (oldEnd > prefix &&
        newEnd > prefix &&
        oldLines[oldEnd - 1] == newLines[newEnd - 1]) {
      oldEnd--;
      newEnd--;
    }

    final result = <DiffLine>[];
    var added = 0;
    var removed = 0;

    for (var i = 0; i < prefix; i++) {
      result.add(
        DiffLine(
          kind: DiffLineKind.equal,
          text: oldLines[i],
          oldLineNumber: i + 1,
          newLineNumber: i + 1,
        ),
      );
    }

    final midOld = oldLines.sublist(prefix, oldEnd);
    final midNew = newLines.sublist(prefix, newEnd);

    if (midOld.isEmpty) {
      for (var j = 0; j < midNew.length; j++) {
        added++;
        result.add(
          DiffLine(
            kind: DiffLineKind.added,
            text: midNew[j],
            newLineNumber: prefix + j + 1,
          ),
        );
      }
    } else if (midNew.isEmpty) {
      for (var i = 0; i < midOld.length; i++) {
        removed++;
        result.add(
          DiffLine(
            kind: DiffLineKind.removed,
            text: midOld[i],
            oldLineNumber: prefix + i + 1,
          ),
        );
      }
    } else if (midOld.length * midNew.length <= _maxLcsMatrixCells) {
      final n = midOld.length;
      final m = midNew.length;
      // Bottom-up LCS length table.
      final dp = List.generate(n + 1, (_) => List<int>.filled(m + 1, 0));
      for (var i = n - 1; i >= 0; i--) {
        for (var j = m - 1; j >= 0; j--) {
          if (midOld[i] == midNew[j]) {
            dp[i][j] = dp[i + 1][j + 1] + 1;
          } else {
            dp[i][j] = math.max(dp[i + 1][j], dp[i][j + 1]);
          }
        }
      }

      var i = 0;
      var j = 0;
      while (i < n && j < m) {
        if (midOld[i] == midNew[j]) {
          result.add(
            DiffLine(
              kind: DiffLineKind.equal,
              text: midOld[i],
              oldLineNumber: prefix + i + 1,
              newLineNumber: prefix + j + 1,
            ),
          );
          i++;
          j++;
        } else if (dp[i + 1][j] >= dp[i][j + 1]) {
          removed++;
          result.add(
            DiffLine(
              kind: DiffLineKind.removed,
              text: midOld[i],
              oldLineNumber: prefix + i + 1,
            ),
          );
          i++;
        } else {
          added++;
          result.add(
            DiffLine(
              kind: DiffLineKind.added,
              text: midNew[j],
              newLineNumber: prefix + j + 1,
            ),
          );
          j++;
        }
      }
      while (i < n) {
        removed++;
        result.add(
          DiffLine(
            kind: DiffLineKind.removed,
            text: midOld[i],
            oldLineNumber: prefix + i + 1,
          ),
        );
        i++;
      }
      while (j < m) {
        added++;
        result.add(
          DiffLine(
            kind: DiffLineKind.added,
            text: midNew[j],
            newLineNumber: prefix + j + 1,
          ),
        );
        j++;
      }
    } else {
      // Very large changed block fallback: show removed block then added block.
      for (var i = 0; i < midOld.length; i++) {
        removed++;
        result.add(
          DiffLine(
            kind: DiffLineKind.removed,
            text: midOld[i],
            oldLineNumber: prefix + i + 1,
          ),
        );
      }
      for (var j = 0; j < midNew.length; j++) {
        added++;
        result.add(
          DiffLine(
            kind: DiffLineKind.added,
            text: midNew[j],
            newLineNumber: prefix + j + 1,
          ),
        );
      }
    }

    final suffixLen = oldLines.length - oldEnd;
    for (var s = 0; s < suffixLen; s++) {
      result.add(
        DiffLine(
          kind: DiffLineKind.equal,
          text: oldLines[oldEnd + s],
          oldLineNumber: oldEnd + s + 1,
          newLineNumber: newEnd + s + 1,
        ),
      );
    }

    return FileDiffResult(
      lines: result,
      addedCount: added,
      removedCount: removed,
    );
  }
}

/// Snapshot of a file's state before it was modified/created in MATE Workroom.
class FileChangeBaseline {
  const FileChangeBaseline({
    required this.filePath,
    required this.existedBefore,
    required this.originalContent,
    required this.capturedAt,
  });

  final String filePath;
  final bool existedBefore;
  final String originalContent;
  final DateTime capturedAt;
}

/// In-memory session tracker of pre-edit file baselines so the user can inspect
/// diffs and discard changes for any file edited by the agent or in the editor.
class FileDiffStore extends ChangeNotifier {
  FileDiffStore._();

  static final FileDiffStore instance = FileDiffStore._();

  final Map<String, FileChangeBaseline> _baselines = {};

  /// All currently tracked file baselines, newest first.
  List<FileChangeBaseline> get entries {
    final list = _baselines.values.toList(growable: false)
      ..sort((a, b) => b.capturedAt.compareTo(a.capturedAt));
    return list;
  }

  int get count => _baselines.length;

  /// Records a baseline for [filePath] if one is not already tracked (preserving
  /// the earliest pre-edit content across multiple consecutive edits until the
  /// user accepts or discards changes).
  void recordBeforeWrite({
    required String filePath,
    required bool existedBefore,
    required String originalContent,
  }) {
    if (_baselines.containsKey(filePath)) {
      notifyListeners();
      return;
    }
    _baselines[filePath] = FileChangeBaseline(
      filePath: filePath,
      existedBefore: existedBefore,
      originalContent: originalContent,
      capturedAt: DateTime.now(),
    );
    notifyListeners();
  }

  FileChangeBaseline? getBaseline(String filePath) => _baselines[filePath];

  void clear(String filePath) {
    if (_baselines.remove(filePath) != null) {
      notifyListeners();
    }
  }

  void clearAll() {
    if (_baselines.isNotEmpty) {
      _baselines.clear();
      notifyListeners();
    }
  }
}
