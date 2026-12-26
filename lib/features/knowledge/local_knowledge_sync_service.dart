import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import '../local_tools/document_text_extractor.dart';
import 'knowledge_models.dart';

/// Scans a user-chosen local folder with symlink-escape protection, computes
/// SHA-256 text hashes for MATE's `local_knowledge` manifest protocol, and
/// chunks uploads within both document-count and request-body byte limits.
class LocalKnowledgeSyncService {
  static const int maxRelativePathChars = 1000;
  static const int defaultMaxBatchBytes = 12 * 1024 * 1024; // 12 MiB (< 64 MiB server max)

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

  /// Computes lowercase hex SHA-256 of UTF-8 [text] as required by
  /// `POST /api/client/knowledge/sources/{id}/manifest` and `PUT .../documents`.
  static String sha256Hex(String text) {
    return sha256.convert(utf8.encode(text)).toString();
  }

  /// Splits [documents] into batches respecting both [maxBatchCount] (server
  /// `batch` limit, default 20) and [maxBatchBytes] (keeps JSON request body
  /// safely below the server's `MAX_REQUEST_BYTES` 64 MiB limit).
  static List<List<KnowledgeDocumentPayload>> chunkDocumentsForUpload(
    List<KnowledgeDocumentPayload> documents, {
    int maxBatchCount = 20,
    int maxBatchBytes = defaultMaxBatchBytes,
  }) {
    if (documents.isEmpty) return const [];
    final safeCount = maxBatchCount.clamp(1, 20);
    final batches = <List<KnowledgeDocumentPayload>>[];
    var current = <KnowledgeDocumentPayload>[];
    var currentBytes = 0;

    for (final doc in documents) {
      final docBytes = utf8.encode(doc.text).length +
          utf8.encode(doc.path).length +
          utf8.encode(doc.title).length +
          256;
      final wouldExceedCount = current.length >= safeCount;
      final wouldExceedBytes =
          current.isNotEmpty && (currentBytes + docBytes) > maxBatchBytes;
      if (wouldExceedCount || wouldExceedBytes) {
        batches.add(current);
        current = <KnowledgeDocumentPayload>[];
        currentBytes = 0;
      }
      current.add(doc);
      currentBytes += docBytes;
    }
    if (current.isNotEmpty) {
      batches.add(current);
    }
    return batches;
  }

  /// Walks [folderPath] and extracts text + SHA-256 hashes for indexable files.
  /// Never follows symlinks outside [folderPath].
  static Future<FolderScanSummary> scanFolder(
    String folderPath, {
    LocalKnowledgeLimits limits = const LocalKnowledgeLimits(),
  }) async {
    final rootDir = Directory(folderPath);
    if (!rootDir.existsSync()) {
      throw FileSystemException('Folder does not exist', folderPath);
    }
    final canonicalRoot = rootDir.resolveSymbolicLinksSync();
    final files = <ScannedKnowledgeFile>[];
    final skipped = <SkippedKnowledgeFile>[];
    var totalChars = 0;

    Future<void> walk(Directory dir) async {
      List<FileSystemEntity> entries;
      try {
        entries = dir.listSync(followLinks: false);
      } catch (_) {
        return;
      }
      entries.sort((a, b) => a.path.compareTo(b.path));

      for (final entity in entries) {
        final name = p.basename(entity.path);
        if (name.startsWith('.') && name != '.env.example') continue;

        final rel = p
            .relative(entity.path, from: canonicalRoot)
            .replaceAll('\\', '/');

        // Resolve symlinks strictly inside canonicalRoot.
        if (entity is Link) {
          try {
            final resolved = File(entity.path).resolveSymbolicLinksSync();
            if (!_isInsideRoot(resolved, canonicalRoot)) {
              skipped.add(
                SkippedKnowledgeFile(
                  relativePath: rel,
                  reason: 'Symlink points outside folder',
                ),
              );
              continue;
            }
          } catch (_) {
            continue;
          }
        }

        if (entity is Directory) {
          if (_ignoredDirNames.contains(name)) continue;
          await walk(entity);
          continue;
        }

        if (entity is! File) continue;

        if (rel.length > maxRelativePathChars) {
          skipped.add(
            SkippedKnowledgeFile(
              relativePath: rel.substring(0, 80),
              reason: 'Path exceeds $maxRelativePathChars characters',
            ),
          );
          continue;
        }

        if (files.length >= limits.documents) {
          skipped.add(
            SkippedKnowledgeFile(
              relativePath: rel,
              reason: 'Document limit (${limits.documents}) reached',
            ),
          );
          continue;
        }

        try {
          final extracted = await DocumentTextExtractor.extractFromFile(entity);
          final text = extracted.content.trim();
          if (text.isEmpty) {
            skipped.add(
              SkippedKnowledgeFile(
                relativePath: rel,
                reason: 'Empty file',
              ),
            );
            continue;
          }
          if (text.length > limits.documentChars) {
            skipped.add(
              SkippedKnowledgeFile(
                relativePath: rel,
                reason:
                    'Exceeds per-document limit (${limits.documentChars} chars)',
              ),
            );
            continue;
          }
          if (totalChars + text.length > limits.sourceChars) {
            skipped.add(
              SkippedKnowledgeFile(
                relativePath: rel,
                reason:
                    'Exceeds total folder limit (${limits.sourceChars} chars)',
              ),
            );
            continue;
          }

          files.add(
            ScannedKnowledgeFile(
              relativePath: rel,
              title: p.basename(rel),
              text: text,
              hash: sha256Hex(text),
            ),
          );
          totalChars += text.length;
        } on DocumentExtractionException catch (e) {
          skipped.add(
            SkippedKnowledgeFile(
              relativePath: rel,
              reason: e.message.split('.').first,
            ),
          );
        } catch (e) {
          skipped.add(
            SkippedKnowledgeFile(
              relativePath: rel,
              reason: 'Unreadable: $e',
            ),
          );
        }
      }
    }

    await walk(Directory(canonicalRoot));
    return FolderScanSummary(
      folderPath: canonicalRoot,
      files: files,
      skipped: skipped,
      totalChars: totalChars,
    );
  }

  static bool _isInsideRoot(String candidate, String canonicalRoot) {
    if (candidate == canonicalRoot) return true;
    final prefix = canonicalRoot.endsWith(Platform.pathSeparator)
        ? canonicalRoot
        : '$canonicalRoot${Platform.pathSeparator}';
    return candidate.startsWith(prefix);
  }
}
