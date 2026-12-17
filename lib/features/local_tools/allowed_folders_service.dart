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
              'Reads a local file inside one of the user-allowed folders ($rootsSummary). Supports UTF-8 text/code, PDF (.pdf), Word (.docx), Excel (.xlsx), PowerPoint (.pptx), and RTF/DOC/ODT.',
          parameters: const {
            'type': 'object',
            'properties': {
              'path': {
                'type': 'string',
                'description':
                    'Absolute path to the file inside an allowed folder.',
              },
            },
            'required': ['path'],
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

    // When listing with an omitted/empty path:
    // - 1 allowed root -> list that root directly
    // - multiple roots -> return the allowed roots so the model sees exact paths
    if (toolName == listDirToolName && requestedPath.isEmpty) {
      final roots = canonicalizeRoots(allowedRoots);
      if (roots.isEmpty) {
        return {'error': 'No allowed folders are configured.'};
      }
      if (roots.length == 1) {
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
          return LocalToolsLimits.enforceResultLimit({
            'path': resolved,
            'format': extracted.format,
            if (extracted.pageCount != null) 'page_count': extracted.pageCount,
            'content': extracted.content,
          });
        } on DocumentExtractionException catch (e) {
          return {'error': e.message};
        }
      }

      return {'error': 'Unknown folder tool: $toolName'};
    } on PathAccessDeniedException catch (e) {
      return {'error': e.message};
    } catch (e) {
      return {'error': 'Failed to execute $toolName: $e'};
    }
  }
}
