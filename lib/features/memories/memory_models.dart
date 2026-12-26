class AgentMemoryItem {
  const AgentMemoryItem({
    required this.id,
    required this.agent,
    required this.kind,
    required this.content,
    this.createdAt,
    this.updatedAt,
    this.expiresAt,
  });

  final int id;
  final String agent;
  final String kind; // 'memory' | 'profile'
  final String content;
  final String? createdAt;
  final String? updatedAt;
  final String? expiresAt;

  bool get isProfile => kind == 'profile';

  factory AgentMemoryItem.fromJson(Map<String, dynamic> json) {
    return AgentMemoryItem(
      id: (json['id'] as num?)?.toInt() ?? 0,
      agent: (json['agent'] as String?) ?? '',
      kind: (json['kind'] as String?) ?? 'memory',
      content: (json['content'] as String?) ?? '',
      createdAt: json['created_at'] as String?,
      updatedAt: json['updated_at'] as String?,
      expiresAt: json['expires_at'] as String?,
    );
  }
}

/// Project-scoped Memory Block from
/// `GET /dashboard/api/agents/{agent_name}/memory-blocks`.
class MemoryBlockItem {
  const MemoryBlockItem({
    required this.id,
    required this.label,
    required this.value,
    required this.agentName,
    this.agents = const [],
    this.description = '',
    this.characterLimit,
    this.readOnly = false,
    this.preserveOnMigration = false,
    this.createdAt,
    this.updatedAt,
  });

  final String id;
  final String label;
  final String value;
  final String agentName;
  final List<String> agents;
  final String description;
  final int? characterLimit;
  final bool readOnly;
  final bool preserveOnMigration;
  final String? createdAt;
  final String? updatedAt;

  List<String> get displayAgents =>
      agents.isNotEmpty ? agents : (agentName.isNotEmpty ? [agentName] : const []);

  MemoryBlockItem copyWith({
    String? value,
    String? description,
    int? characterLimit,
    bool? readOnly,
    bool? preserveOnMigration,
    List<String>? agents,
  }) {
    return MemoryBlockItem(
      id: id,
      label: label,
      value: value ?? this.value,
      agentName: agentName,
      agents: agents ?? this.agents,
      description: description ?? this.description,
      characterLimit: characterLimit ?? this.characterLimit,
      readOnly: readOnly ?? this.readOnly,
      preserveOnMigration: preserveOnMigration ?? this.preserveOnMigration,
      createdAt: createdAt,
      updatedAt: updatedAt,
    );
  }

  factory MemoryBlockItem.fromJson(
    Map<String, dynamic> json, {
    String agentName = '',
  }) {
    final rawMeta = json['metadata'];
    final meta = rawMeta is Map<String, dynamic>
        ? rawMeta
        : const <String, dynamic>{};

    final rawId = json['block_id'] ?? json['id'];
    final label = (json['label'] as String?) ??
        (json['block_label'] as String?) ??
        'Unnamed';
    final id = (rawId != null && rawId.toString().trim().isNotEmpty)
        ? rawId.toString().trim()
        : label;

    final rawLimit = json['limit'] ??
        json['character_limit'] ??
        meta['limit'] ??
        meta['character_limit'];
    int? parsedLimit;
    if (rawLimit is num) {
      parsedLimit = rawLimit.toInt();
    } else if (rawLimit is String && rawLimit.trim().isNotEmpty) {
      parsedLimit = int.tryParse(rawLimit.trim());
    }

    final readOnly = json['read_only'] == true || meta['read_only'] == true;
    final preserve = json['preserve_on_migration'] == true ||
        meta['preserve_on_migration'] == true;

    return MemoryBlockItem(
      id: id,
      label: label,
      value: (json['value'] as String?) ?? '',
      agentName: agentName,
      agents: agentName.isNotEmpty ? [agentName] : const [],
      description: (json['description'] as String?) ?? '',
      characterLimit: parsedLimit,
      readOnly: readOnly,
      preserveOnMigration: preserve,
      createdAt: json['created_at'] as String?,
      updatedAt: json['updated_at'] as String?,
    );
  }
}
