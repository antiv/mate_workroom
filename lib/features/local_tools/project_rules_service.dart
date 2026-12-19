import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:path/path.dart' as p;

class ProjectRulesFile {
  const ProjectRulesFile({
    required this.fileName,
    required this.filePath,
    required this.content,
    required this.estimatedTokens,
  });

  final String fileName;
  final String filePath;
  final String content;
  final int estimatedTokens;
}

/// Discovers project-level agent instructions (`AGENTS.md`, `CLAUDE.md`,
/// `.mate/rules.md`, `.cursorrules`) inside the user's allowed folders.
class ProjectRulesService {
  static const int maxBytes = 16 * 1024;

  static const List<String> _candidateRelPaths = [
    'AGENTS.md',
    'CLAUDE.md',
    '.mate/rules.md',
    '.cursorrules',
  ];

  /// Returns the first matching project rules file found across [allowedFolders],
  /// or `null` if none exists.
  static ProjectRulesFile? discoverSync(List<String> allowedFolders) {
    for (final root in allowedFolders) {
      if (root.trim().isEmpty) continue;
      for (final rel in _candidateRelPaths) {
        final full = p.join(root, rel);
        final f = File(full);
        if (!f.existsSync()) continue;
        try {
          final bytes = f.readAsBytesSync();
          if (bytes.isEmpty) continue;
          final sliced = bytes.length > maxBytes
              ? bytes.sublist(0, maxBytes)
              : bytes;
          final text = utf8.decode(sliced, allowMalformed: true).trim();
          if (text.isEmpty) continue;
          return ProjectRulesFile(
            fileName: rel,
            filePath: f.path,
            content: text,
            estimatedTokens: math.max(1, (text.length / 4.0).ceil()),
          );
        } catch (_) {}
      }
    }
    return null;
  }

  /// Collects up to [maxFiles] project file paths across [allowedFolders] for
  /// `@` mention autocomplete, skipping VCS/build directories.
  static List<String> indexFilesSync(
    List<String> allowedFolders, {
    int maxFiles = 600,
  }) {
    const ignored = {
      '.git',
      '.dart_tool',
      '.idea',
      '.vscode',
      '.gradle',
      '.venv',
      'venv',
      'node_modules',
      'build',
      'dist',
      'target',
      '__pycache__',
      'Pods',
    };
    final results = <String>[];
    for (final root in allowedFolders) {
      final dir = Directory(root);
      if (!dir.existsSync()) continue;
      final queue = <Directory>[dir];
      while (queue.isNotEmpty && results.length < maxFiles) {
        final cur = queue.removeAt(0);
        try {
          for (final ent in cur.listSync(followLinks: false)) {
            final name = p.basename(ent.path);
            if (ent is Directory) {
              if (!ignored.contains(name)) queue.add(ent);
            } else if (ent is File) {
              results.add(ent.path);
              if (results.length >= maxFiles) break;
            }
          }
        } catch (_) {}
      }
    }
    results.sort();
    return results;
  }
}
