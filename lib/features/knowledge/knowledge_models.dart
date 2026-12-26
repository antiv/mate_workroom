class LocalKnowledgeLimits {
  const LocalKnowledgeLimits({
    this.sourcesPerProject = 5,
    this.documents = 2000,
    this.documentChars = 1000000,
    this.sourceChars = 50000000,
    this.batch = 20,
  });

  final int sourcesPerProject;
  final int documents;
  final int documentChars;
  final int sourceChars;
  final int batch;

  factory LocalKnowledgeLimits.fromJson(Map<String, dynamic> json) {
    return LocalKnowledgeLimits(
      sourcesPerProject: (json['sources_per_project'] as num?)?.toInt() ?? 5,
      documents: (json['documents'] as num?)?.toInt() ?? 2000,
      documentChars: (json['document_chars'] as num?)?.toInt() ?? 1000000,
      sourceChars: (json['source_chars'] as num?)?.toInt() ?? 50000000,
      batch: (json['batch'] as num?)?.toInt() ?? 20,
    );
  }
}

class LocalKnowledgeSource {
  const LocalKnowledgeSource({
    required this.id,
    required this.projectId,
    required this.name,
    this.sharing = 'no',
    this.documents = 0,
    this.createdAt,
  });

  final int id;
  final int projectId;
  final String name;
  final String sharing; // 'no' | 'requested' | 'yes'
  final int documents;
  final String? createdAt;

  bool get isSharedOrRequested => sharing == 'requested' || sharing == 'yes';

  factory LocalKnowledgeSource.fromJson(Map<String, dynamic> json) {
    return LocalKnowledgeSource(
      id: (json['id'] as num?)?.toInt() ?? 0,
      projectId: (json['project_id'] as num?)?.toInt() ?? 0,
      name: (json['name'] as String?) ?? '',
      sharing: (json['sharing'] as String?) ?? 'no',
      documents: (json['documents'] as num?)?.toInt() ?? 0,
      createdAt: json['created_at'] as String?,
    );
  }
}

class LocalKnowledgeSourcesResponse {
  const LocalKnowledgeSourcesResponse({
    required this.sources,
    this.limits = const LocalKnowledgeLimits(),
  });

  final List<LocalKnowledgeSource> sources;
  final LocalKnowledgeLimits limits;

  factory LocalKnowledgeSourcesResponse.fromJson(Map<String, dynamic> json) {
    final rawSources = json['sources'];
    final rawLimits = json['limits'];
    return LocalKnowledgeSourcesResponse(
      sources: rawSources is List
          ? rawSources
              .whereType<Map<String, dynamic>>()
              .map(LocalKnowledgeSource.fromJson)
              .toList(growable: false)
          : const [],
      limits: rawLimits is Map<String, dynamic>
          ? LocalKnowledgeLimits.fromJson(rawLimits)
          : const LocalKnowledgeLimits(),
    );
  }
}

class KnowledgeManifestEntry {
  const KnowledgeManifestEntry({
    required this.path,
    required this.hash,
  });

  final String path;
  final String hash;

  Map<String, dynamic> toJson() => {
        'path': path,
        'hash': hash,
      };
}

class KnowledgeManifestResult {
  const KnowledgeManifestResult({
    required this.send,
    required this.deleted,
    required this.kept,
  });

  final List<String> send;
  final int deleted;
  final int kept;

  factory KnowledgeManifestResult.fromJson(Map<String, dynamic> json) {
    final rawSend = json['send'];
    return KnowledgeManifestResult(
      send: rawSend is List
          ? rawSend.map((e) => e.toString()).toList(growable: false)
          : const [],
      deleted: (json['deleted'] as num?)?.toInt() ?? 0,
      kept: (json['kept'] as num?)?.toInt() ?? 0,
    );
  }
}

class KnowledgeDocumentPayload {
  const KnowledgeDocumentPayload({
    required this.path,
    required this.title,
    required this.text,
    required this.hash,
  });

  final String path;
  final String title;
  final String text;
  final String hash;

  Map<String, dynamic> toJson() => {
        'path': path,
        'title': title,
        'text': text,
        'hash': hash,
      };
}

class KnowledgeDocumentsUploadResult {
  const KnowledgeDocumentsUploadResult({
    required this.written,
    required this.unchanged,
  });

  final int written;
  final int unchanged;

  factory KnowledgeDocumentsUploadResult.fromJson(Map<String, dynamic> json) {
    return KnowledgeDocumentsUploadResult(
      written: (json['written'] as num?)?.toInt() ?? 0,
      unchanged: (json['unchanged'] as num?)?.toInt() ?? 0,
    );
  }
}

class ScannedKnowledgeFile {
  const ScannedKnowledgeFile({
    required this.relativePath,
    required this.title,
    required this.text,
    required this.hash,
  });

  final String relativePath;
  final String title;
  final String text;
  final String hash;

  KnowledgeManifestEntry toManifestEntry() =>
      KnowledgeManifestEntry(path: relativePath, hash: hash);

  KnowledgeDocumentPayload toDocumentPayload() => KnowledgeDocumentPayload(
        path: relativePath,
        title: title,
        text: text,
        hash: hash,
      );
}

class SkippedKnowledgeFile {
  const SkippedKnowledgeFile({
    required this.relativePath,
    required this.reason,
  });

  final String relativePath;
  final String reason;
}

class FolderScanSummary {
  const FolderScanSummary({
    required this.folderPath,
    required this.files,
    required this.skipped,
    required this.totalChars,
  });

  final String folderPath;
  final List<ScannedKnowledgeFile> files;
  final List<SkippedKnowledgeFile> skipped;
  final int totalChars;
}

class KnowledgeSyncSummary {
  const KnowledgeSyncSummary({
    required this.written,
    required this.unchanged,
    required this.kept,
    required this.deleted,
    required this.skippedCount,
  });

  final int written;
  final int unchanged;
  final int kept;
  final int deleted;
  final int skippedCount;
}
