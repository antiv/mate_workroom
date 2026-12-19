import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../../core/models/chat_models.dart';
import '../chat/file_diff_utils.dart';
import 'document_text_extractor.dart';
import 'document_writer.dart';
import 'local_tools_limits.dart';
import 'local_tools_models.dart';

class PathAccessDeniedException implements Exception {
  const PathAccessDeniedException(this.message);

  final String message;

  @override
  String toString() => 'PathAccessDeniedException: $message';
}

/// Enforces canonical path resolution and symlink-escape protection for
/// user-approved local folders.
class AllowedFoldersService {
  static const String listDirToolName = 'local_list_directory';
  static const String readFileToolName = 'local_read_file';
  static const String writeFileToolName = 'local_write_file';
  static const String editFileToolName = 'local_edit_file';
  static const String grepToolName = 'local_grep';
  static const String findFilesToolName = 'local_find_files';

  static bool isFolderTool(String name) =>
      name == listDirToolName ||
      name == readFileToolName ||
      name == writeFileToolName ||
      name == editFileToolName ||
      name == grepToolName ||
      name == findFilesToolName;

  static const Set<String> _ignoredDirNames = {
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

  static const Set<String> _binaryExts = {
    '.png',
    '.jpg',
    '.jpeg',
    '.gif',
    '.webp',
    '.bmp',
    '.ico',
    '.pdf',
    '.docx',
    '.xlsx',
    '.pptx',
    '.zip',
    '.tar',
    '.gz',
    '.7z',
    '.dmg',
    '.exe',
    '.dll',
    '.so',
    '.dylib',
    '.mp3',
    '.mp4',
    '.mov',
    '.woff',
    '.woff2',
    '.ttf',
    '.otf',
  };

  /// Returns canonicalized existing allowed root directories.
  static List<String> canonicalizeRoots(List<String> roots) {
    final canonical = <String>[];
    for (final raw in roots) {
      final dir = Directory(raw);
      if (!dir.existsSync()) continue;
      try {
        canonical.add(dir.resolveSymbolicLinksSync());
      } catch (_) {}
    }
    return canonical;
  }

  /// Resolves [requestedPath] to a canonical path and verifies that it resides
  /// inside one of [allowedRoots]. Any symlink escaping an allowed root or
  /// `..` traversal throws [PathAccessDeniedException].
  static String resolveAllowedPath({
    required String requestedPath,
    required List<String> allowedRoots,
  }) {
    final trimmed = requestedPath.trim();
    if (trimmed.isEmpty) {
      throw const PathAccessDeniedException('Path cannot be empty.');
    }

    final canonicalRoots = canonicalizeRoots(allowedRoots);
    if (canonicalRoots.isEmpty) {
      throw const PathAccessDeniedException(
        'No allowed folders are configured.',
      );
    }

    final normalized = p.normalize(p.absolute(trimmed));

    // Resolve symlinks strictly via the OS.
    String resolved;
    final entityType = FileSystemEntity.typeSync(normalized, followLinks: true);
    if (entityType == FileSystemEntityType.notFound) {
      throw PathAccessDeniedException('Path does not exist: $requestedPath');
    }

    try {
      if (entityType == FileSystemEntityType.directory) {
        resolved = Directory(normalized).resolveSymbolicLinksSync();
      } else {
        resolved = File(normalized).resolveSymbolicLinksSync();
      }
    } catch (e) {
      throw PathAccessDeniedException(
        'Could not resolve path "$requestedPath": $e',
      );
    }

    final isInside = canonicalRoots.any(
      (root) => p.equals(root, resolved) || p.isWithin(root, resolved),
    );
    if (!isInside) {
      throw PathAccessDeniedException(
        'Access denied: "$requestedPath" resolves outside allowed folders.',
      );
    }

    return resolved;
  }

  /// Resolves a destination file path for writing (which may not exist yet)
  /// and strictly enforces that its existing ancestor directory AND target
  /// (if it already exists or is a symlink) stay inside [allowedRoots].
  static String resolveAllowedWritePath({
    required String requestedPath,
    required List<String> allowedRoots,
  }) {
    final trimmed = requestedPath.trim();
    if (trimmed.isEmpty) {
      throw const PathAccessDeniedException('Path cannot be empty.');
    }

    final canonicalRoots = canonicalizeRoots(allowedRoots);
    if (canonicalRoots.isEmpty) {
      throw const PathAccessDeniedException(
        'No allowed folders are configured.',
      );
    }

    final normalized = p.normalize(p.absolute(trimmed));

    // If the target already exists (including as a symlink), resolve it directly.
    if (FileSystemEntity.typeSync(normalized, followLinks: false) !=
        FileSystemEntityType.notFound) {
      return resolveAllowedPath(
        requestedPath: normalized,
        allowedRoots: allowedRoots,
      );
    }

    // Walk up until we find the nearest existing ancestor directory and collect
    // the non-existent trailing path segments.
    var cursor = p.dirname(normalized);
    final trailingSegments = <String>[p.basename(normalized)];
    while (FileSystemEntity.typeSync(cursor, followLinks: false) ==
        FileSystemEntityType.notFound) {
      final parent = p.dirname(cursor);
      if (parent == cursor) {
        throw PathAccessDeniedException(
          'Access denied: no existing ancestor for "$requestedPath".',
        );
      }
      trailingSegments.add(p.basename(cursor));
      cursor = parent;
    }

    final resolvedAncestor = resolveAllowedPath(
      requestedPath: cursor,
      allowedRoots: allowedRoots,
    );
    final finalPath = p.normalize(
      p.joinAll([resolvedAncestor, ...trailingSegments.reversed]),
    );

    final isInside = canonicalRoots.any(
      (root) => p.equals(root, finalPath) || p.isWithin(root, finalPath),
    );
    if (!isInside) {
      throw PathAccessDeniedException(
        'Access denied: "$requestedPath" resolves outside allowed folders.',
      );
    }

    return finalPath;
  }

  static List<LocalToolDescriptor> buildFolderTools(List<String> allowedRoots) {
    if (allowedRoots.isEmpty) return const [];
    final rootsSummary = allowedRoots.join(', ');
    return [
      LocalToolDescriptor(
        sourceLabel: 'Allowed Folders',
        declaration: ClientToolDeclaration(
          name: listDirToolName,
          description:
              'Lists files and subdirectories inside one of the user-allowed local folders ($rootsSummary). If path is omitted, lists the contents of the allowed folder (or lists all allowed root folders if multiple are configured).',
          parameters: {
            'type': 'object',
            'properties': {
              'path': {
                'type': 'string',
                'description':
                    'Optional absolute path inside an allowed folder ($rootsSummary). Leave empty to list the allowed root.',
              },
            },
          },
        ),
      ),
      LocalToolDescriptor(
        sourceLabel: 'Allowed Folders',
        declaration: ClientToolDeclaration(
          name: readFileToolName,
          description:
              'Reads a local file inside one of the user-allowed folders ($rootsSummary). Supports UTF-8 text/code (with optional start_line/end_line 1-based range), PDF (.pdf), Word (.docx), Excel (.xlsx), PowerPoint (.pptx), and RTF/DOC/ODT.',
          parameters: const {
            'type': 'object',
            'properties': {
              'path': {
                'type': 'string',
                'description':
                    'Absolute or relative path to the file inside an allowed folder.',
              },
              'start_line': {
                'type': 'integer',
                'description':
                    'Optional 1-based starting line number (inclusive) for reading a slice of a text/code file.',
              },
              'end_line': {
                'type': 'integer',
                'description':
                    'Optional 1-based ending line number (inclusive) for reading a slice of a text/code file.',
              },
            },
            'required': ['path'],
          },
        ),
      ),
      LocalToolDescriptor(
        sourceLabel: 'Allowed Folders',
        declaration: ClientToolDeclaration(
          name: editFileToolName,
          description:
              'Performs a surgical search-and-replace edit on an existing text/code file inside one of the user-allowed folders ($rootsSummary). Prefer this over local_write_file when modifying part of an existing file so only the changed lines are updated.',
          parameters: const {
            'type': 'object',
            'properties': {
              'path': {
                'type': 'string',
                'description':
                    'Path to the existing text/code file inside an allowed folder.',
              },
              'target': {
                'type': 'string',
                'description':
                    'Exact existing text block to find and replace (include surrounding lines if needed to make it unique).',
              },
              'replacement': {
                'type': 'string',
                'description':
                    'Replacement text block (use empty string to delete target).',
              },
              'replace_all': {
                'type': 'boolean',
                'description':
                    'If true, replaces every occurrence of target. Defaults to false (requires target to be unique).',
              },
            },
            'required': ['path', 'target', 'replacement'],
          },
        ),
      ),
      LocalToolDescriptor(
        sourceLabel: 'Allowed Folders',
        declaration: ClientToolDeclaration(
          name: grepToolName,
          description:
              'Recursively searches for text or a regex pattern across files inside the user-allowed folders ($rootsSummary), skipping .git/build/node_modules and binary files. Returns matching file paths, 1-based line numbers, and line text.',
          parameters: const {
            'type': 'object',
            'properties': {
              'query': {
                'type': 'string',
                'description': 'Text substring or regular expression to search for.',
              },
              'path': {
                'type': 'string',
                'description':
                    'Optional file or directory path inside an allowed folder. Defaults to the allowed root.',
              },
              'is_regex': {
                'type': 'boolean',
                'description': 'Treat query as a regular expression (default false).',
              },
              'case_sensitive': {
                'type': 'boolean',
                'description': 'Case-sensitive search (default false).',
              },
              'file_extension': {
                'type': 'string',
                'description':
                    'Optional extension filter, e.g. ".dart", ".py", "ts".',
              },
              'max_results': {
                'type': 'integer',
                'description': 'Max matching lines to return (default 50, max 200).',
              },
            },
            'required': ['query'],
          },
        ),
      ),
      LocalToolDescriptor(
        sourceLabel: 'Allowed Folders',
        declaration: ClientToolDeclaration(
          name: findFilesToolName,
          description:
              'Recursively finds files inside the user-allowed folders ($rootsSummary), skipping .git/build/node_modules. Optionally filters by filename glob or substring (e.g. "*.dart", "*test*", "pubspec.yaml").',
          parameters: const {
            'type': 'object',
            'properties': {
              'pattern': {
                'type': 'string',
                'description':
                    'Optional filename glob (* and ?) or substring filter (case-insensitive).',
              },
              'path': {
                'type': 'string',
                'description':
                    'Optional subdirectory inside an allowed folder. Defaults to the allowed root.',
              },
              'max_results': {
                'type': 'integer',
                'description': 'Max file paths to return (default 100, max 300).',
              },
            },
          },
        ),
      ),
      LocalToolDescriptor(
        sourceLabel: 'Allowed Folders',
        declaration: ClientToolDeclaration(
          name: writeFileToolName,
          description:
              'Creates or overwrites a local file inside one of the user-allowed folders ($rootsSummary). Supports plain text/Markdown/JSON/CSV/code, PDF (.pdf), Word (.docx), Excel (.xlsx), and PowerPoint (.pptx). IMPORTANT: When converting an existing local file (e.g. .md or .docx to .pdf), pass source_path instead of re-typing the full content — it is instant!',
          parameters: {
            'type': 'object',
            'properties': {
              'path': {
                'type': 'string',
                'description':
                    'Target file path inside an allowed folder ($rootsSummary), e.g. report.pdf, summary.docx, data.xlsx, slides.pptx, or notes.md.',
              },
              'source_path': {
                'type': 'string',
                'description':
                    'Optional path to an existing local file inside an allowed folder whose text content should be converted directly into the target format (use this instead of repeating large content).',
              },
              'content': {
                'type': 'string',
                'description':
                    'Text/Markdown content to write (omit when using source_path). For .xlsx, comma- or tab-separated lines; for .pptx, separate slides with --- on its own line.',
              },
              'title': {
                'type': 'string',
                'description': 'Optional document title for .pdf, .docx, or .pptx.',
              },
            },
            'required': ['path'],
          },
        ),
      ),
    ];
  }

  static Future<Map<String, dynamic>> executeFolderTool({
    required String toolName,
    required Map<String, dynamic> args,
    required List<String> allowedRoots,
  }) async {
    var requestedPath = (args['path'] as String? ?? '').trim();

    // When listing/searching with an omitted/empty path, default to the allowed root.
    if ((toolName == listDirToolName ||
            toolName == grepToolName ||
            toolName == findFilesToolName) &&
        requestedPath.isEmpty) {
      final roots = canonicalizeRoots(allowedRoots);
      if (roots.isEmpty) {
        return {'error': 'No allowed folders are configured.'};
      }
      if (roots.length == 1 ||
          toolName == grepToolName ||
          toolName == findFilesToolName) {
        requestedPath = roots.first;
      } else {
        return {
          'allowed_roots': roots,
          'entries': [
            for (final r in roots)
              {'name': p.basename(r), 'path': r, 'type': 'directory'},
          ],
        };
      }
    }

    // If the model passed a relative path (e.g. "development" or "notes.txt"),
    // resolve it against a matching allowed root before canonical security check.
    if (requestedPath.isNotEmpty && !p.isAbsolute(requestedPath)) {
      final roots = canonicalizeRoots(allowedRoots);
      if (toolName == writeFileToolName && roots.isNotEmpty) {
        requestedPath = p.join(roots.first, requestedPath);
      } else {
        for (final root in roots) {
          if (p.basename(root) == requestedPath) {
            requestedPath = root;
            break;
          }
          final candidate = p.join(root, requestedPath);
          if (FileSystemEntity.typeSync(candidate, followLinks: true) !=
              FileSystemEntityType.notFound) {
            requestedPath = candidate;
            break;
          }
        }
      }
    }

    try {
      if (toolName == writeFileToolName) {
        final resolvedWrite = resolveAllowedWritePath(
          requestedPath: requestedPath,
          allowedRoots: allowedRoots,
        );
        var content = (args['content'] as String?) ?? '';
        final rawSourcePath = (args['source_path'] as String?)?.trim() ?? '';
        if (rawSourcePath.isNotEmpty) {
          var srcPath = rawSourcePath;
          if (!p.isAbsolute(srcPath)) {
            final roots = canonicalizeRoots(allowedRoots);
            for (final root in roots) {
              final candidate = p.join(root, srcPath);
              if (FileSystemEntity.typeSync(candidate, followLinks: true) !=
                  FileSystemEntityType.notFound) {
                srcPath = candidate;
                break;
              }
            }
          }
          final resolvedSource = resolveAllowedPath(
            requestedPath: srcPath,
            allowedRoots: allowedRoots,
          );
          final extracted =
              await DocumentTextExtractor.extractFromFile(File(resolvedSource));
          content = extracted.content;
        }
        final title = args['title'] as String?;
        final rawRows = args['rows'];
        final rows = rawRows is List
            ? rawRows.whereType<List<dynamic>>().toList(growable: false)
            : null;
        final targetFile = File(resolvedWrite);
        final existedBefore = targetFile.existsSync();
        var previousText = '';
        if (existedBefore) {
          try {
            final stat = targetFile.statSync();
            if (stat.size <= 512 * 1024) {
              previousText = utf8.decode(
                await targetFile.readAsBytes(),
                allowMalformed: true,
              );
            }
          } catch (_) {
            // Best-effort baseline read.
          }
        }
        final written = await DocumentWriter.writeFile(
          file: targetFile,
          content: content,
          title: title,
          rows: rows,
        );
        // Track baseline for all text/code files (everything except binary office docs)
        // so Workroom can display Git-style diffs and offer one-click Discard Changes.
        if (!const {'pdf', 'docx', 'xlsx', 'pptx'}.contains(written.format)) {
          FileDiffStore.instance.recordBeforeWrite(
            filePath: written.path,
            existedBefore: existedBefore,
            originalContent: previousText,
          );
        }
        return {
          'status': existedBefore ? 'modified' : 'written',
          'existed_before': existedBefore,
          'path': written.path,
          'format': written.format,
          'bytes': written.bytesWritten,
        };
      }

      final resolved = resolveAllowedPath(
        requestedPath: requestedPath,
        allowedRoots: allowedRoots,
      );

      if (toolName == listDirToolName) {
        final dir = Directory(resolved);
        if (!dir.existsSync()) {
          return {'error': 'Not a directory: $requestedPath'};
        }
        final entries = <Map<String, dynamic>>[];
        await for (final entity in dir.list(followLinks: false)) {
          final stat = await entity.stat();
          entries.add({
            'name': p.basename(entity.path),
            'path': entity.path,
            'type': stat.type.toString(),
            'size': stat.size,
          });
          if (entries.length >= 200) break;
        }
        entries.sort(
          (a, b) => (a['name'] as String).compareTo(b['name'] as String),
        );
        return LocalToolsLimits.enforceResultLimit({
          'path': resolved,
          'entries': entries,
        });
      }

      if (toolName == readFileToolName) {
        final file = File(resolved);
        if (!file.existsSync()) {
          return {'error': 'Not a file: $requestedPath'};
        }
        try {
          final extracted = await DocumentTextExtractor.extractFromFile(file);
          final startLine = (args['start_line'] as num?)?.toInt();
          final endLine = (args['end_line'] as num?)?.toInt();
          if (startLine != null || endLine != null) {
            final allLines =
                extracted.content.replaceAll('\r\n', '\n').split('\n');
            final totalLines = allLines.length;
            final s = (startLine ?? 1).clamp(1, totalLines);
            final e = (endLine ?? totalLines).clamp(s, totalLines);
            final buf = StringBuffer();
            for (var i = s; i <= e; i++) {
              buf.writeln('$i: ${allLines[i - 1]}');
            }
            return LocalToolsLimits.enforceResultLimit({
              'path': resolved,
              'format': extracted.format,
              'start_line': s,
              'end_line': e,
              'total_lines': totalLines,
              'content': buf.toString(),
            });
          }
          return LocalToolsLimits.enforceResultLimit({
            'path': resolved,
            'format': extracted.format,
            if (extracted.pageCount != null) 'page_count': extracted.pageCount,
            'total_lines':
                extracted.content.replaceAll('\r\n', '\n').split('\n').length,
            'content': extracted.content,
          });
        } on DocumentExtractionException catch (e) {
          return {'error': e.message};
        }
      }

      if (toolName == editFileToolName) {
        final file = File(resolved);
        if (!file.existsSync()) {
          return {'error': 'File not found: $requestedPath'};
        }
        final target = args['target'] as String?;
        final replacement = args['replacement'] as String?;
        final replaceAll = (args['replace_all'] as bool?) ?? false;
        if (target == null || target.isEmpty) {
          return {'error': 'target must be a non-empty string.'};
        }
        if (replacement == null) {
          return {'error': 'replacement must be provided (use "" to delete).'};
        }
        final original = utf8.decode(
          await file.readAsBytes(),
          allowMalformed: false,
        );
        final occurrences = target.allMatches(original).length;
        if (occurrences == 0) {
          return {
            'error':
                'Target text not found in $requestedPath. Re-read the file to match exact whitespace and indentation.',
          };
        }
        if (!replaceAll && occurrences > 1) {
          return {
            'error':
                'Target text matched $occurrences times in $requestedPath. Include more surrounding lines to make it unique, or set replace_all: true.',
          };
        }
        FileDiffStore.instance.recordBeforeWrite(
          filePath: resolved,
          existedBefore: true,
          originalContent: original,
        );
        final updated = replaceAll
            ? original.replaceAll(target, replacement)
            : original.replaceFirst(target, replacement);
        await file.writeAsString(updated, flush: true);
        final diff = LineDiffEngine.compute(original, updated);
        return {
          'status': 'edited',
          'existed_before': true,
          'path': resolved,
          'replacements': replaceAll ? occurrences : 1,
          'added_lines': diff.addedCount,
          'removed_lines': diff.removedCount,
        };
      }

      if (toolName == grepToolName) {
        final query = (args['query'] as String? ?? '');
        if (query.isEmpty) {
          return {'error': 'query cannot be empty.'};
        }
        final isRegex = (args['is_regex'] as bool?) ?? false;
        final caseSensitive = (args['case_sensitive'] as bool?) ?? false;
        var extFilter = (args['file_extension'] as String? ?? '').trim().toLowerCase();
        if (extFilter.isNotEmpty && !extFilter.startsWith('.')) {
          extFilter = '.$extFilter';
        }
        final maxResults =
            ((args['max_results'] as num?)?.toInt() ?? 50).clamp(1, 200);

        RegExp? regex;
        if (isRegex) {
          try {
            regex = RegExp(query, caseSensitive: caseSensitive);
          } catch (e) {
            return {'error': 'Invalid regex "$query": $e'};
          }
        }
        final lowerQuery = caseSensitive ? query : query.toLowerCase();

        final matches = <Map<String, dynamic>>[];
        var truncated = false;

        Future<void> scanFile(File f) async {
          if (matches.length >= maxResults) {
            truncated = true;
            return;
          }
          final ext = p.extension(f.path).toLowerCase();
          if (_binaryExts.contains(ext)) return;
          if (extFilter.isNotEmpty && ext != extFilter) return;
          try {
            final stat = f.statSync();
            if (stat.size > 1024 * 1024) return;
            final bytes = await f.readAsBytes();
            // Quick NUL-byte check to skip binary files without extension.
            final checkLen = bytes.length < 512 ? bytes.length : 512;
            for (var i = 0; i < checkLen; i++) {
              if (bytes[i] == 0) return;
            }
            final text = utf8.decode(bytes, allowMalformed: true);
            final lines = text.replaceAll('\r\n', '\n').split('\n');
            for (var i = 0; i < lines.length; i++) {
              final line = lines[i];
              final hit = regex != null
                  ? regex.hasMatch(line)
                  : (caseSensitive
                      ? line.contains(query)
                      : line.toLowerCase().contains(lowerQuery));
              if (hit) {
                matches.add({
                  'path': f.path,
                  'line': i + 1,
                  'text': line.length > 240 ? '${line.substring(0, 240)}…' : line,
                });
                if (matches.length >= maxResults) {
                  truncated = true;
                  return;
                }
              }
            }
          } catch (_) {
            // Skip unreadable files.
          }
        }

        final entityType = FileSystemEntity.typeSync(resolved, followLinks: false);
        if (entityType == FileSystemEntityType.file) {
          await scanFile(File(resolved));
        } else if (entityType == FileSystemEntityType.directory) {
          final queue = <Directory>[Directory(resolved)];
          while (queue.isNotEmpty && !truncated) {
            final dir = queue.removeAt(0);
            try {
              await for (final ent in dir.list(followLinks: false)) {
                if (truncated) break;
                final name = p.basename(ent.path);
                if (ent is Directory) {
                  if (!_ignoredDirNames.contains(name)) {
                    queue.add(ent);
                  }
                } else if (ent is File) {
                  await scanFile(ent);
                }
              }
            } catch (_) {}
          }
        } else {
          return {'error': 'Path not found: $requestedPath'};
        }

        return LocalToolsLimits.enforceResultLimit({
          'root': resolved,
          'query': query,
          'match_count': matches.length,
          'truncated': truncated,
          'matches': matches,
        });
      }

      if (toolName == findFilesToolName) {
        final pattern = (args['pattern'] as String? ?? '').trim();
        final maxResults =
            ((args['max_results'] as num?)?.toInt() ?? 100).clamp(1, 300);

        RegExp? globRegex;
        if (pattern.contains('*') || pattern.contains('?')) {
          final escaped = RegExp.escape(pattern)
              .replaceAll(r'\*', '.*')
              .replaceAll(r'\?', '.');
          globRegex = RegExp('^$escaped\$', caseSensitive: false);
        }
        final lowerPattern = pattern.toLowerCase();

        final dir = Directory(resolved);
        if (!dir.existsSync()) {
          return {'error': 'Not a directory: $requestedPath'};
        }

        final files = <String>[];
        var truncated = false;
        final queue = <Directory>[dir];
        while (queue.isNotEmpty && !truncated) {
          final cur = queue.removeAt(0);
          try {
            await for (final ent in cur.list(followLinks: false)) {
              final name = p.basename(ent.path);
              if (ent is Directory) {
                if (!_ignoredDirNames.contains(name)) {
                  queue.add(ent);
                }
              } else if (ent is File) {
                final rel = p.relative(ent.path, from: resolved);
                final matched = pattern.isEmpty ||
                    (globRegex != null
                        ? (globRegex.hasMatch(name) || globRegex.hasMatch(rel))
                        : rel.toLowerCase().contains(lowerPattern));
                if (matched) {
                  files.add(ent.path);
                  if (files.length >= maxResults) {
                    truncated = true;
                    break;
                  }
                }
              }
            }
          } catch (_) {}
        }
        files.sort();
        return LocalToolsLimits.enforceResultLimit({
          'root': resolved,
          'count': files.length,
          'truncated': truncated,
          'files': files,
        });
      }

      return {'error': 'Unknown folder tool: $toolName'};
    } on PathAccessDeniedException catch (e) {
      return {'error': e.message};
    } catch (e) {
      return {'error': 'Failed to execute $toolName: $e'};
    }
  }
}
