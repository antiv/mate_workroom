import 'dart:convert';

import '../../core/models/chat_models.dart';
import 'local_tools_models.dart';

/// Enforces the MATE 2.3 `client_tools` contract limits:
/// - ≤ 64 tools
/// - ≤ 16 KB per tool JSON schema
/// - ≤ 256 KB per tool result JSON
/// - Tool names matching `^[A-Za-z_][A-Za-z0-9_.\-]{0,63}$`, no duplicates
class LocalToolsLimits {
  static const int maxTools = 64;
  static const int maxSchemaBytes = 16 * 1024;
  static const int maxResultBytes = 256 * 1024;

  static final RegExp validNameRegex =
      RegExp(r'^[A-Za-z_][A-Za-z0-9_.\-]{0,63}$');

  static bool isValidToolName(String name) => validNameRegex.hasMatch(name);

  static String sanitizeToolName(String raw) {
    var cleaned = raw.replaceAll(RegExp(r'[^A-Za-z0-9_.\-]'), '_');
    if (cleaned.isEmpty || !RegExp(r'^[A-Za-z_]').hasMatch(cleaned)) {
      cleaned = '_$cleaned';
    }
    if (cleaned.length > 64) {
      cleaned = cleaned.substring(0, 64);
    }
    return cleaned;
  }

  /// Filters and caps [candidates] to comply with MATE server limits.
  static List<LocalToolDescriptor> enforceToolListLimits(
    Iterable<LocalToolDescriptor> candidates,
  ) {
    final result = <LocalToolDescriptor>[];
    final seenNames = <String>{};

    for (final item in candidates) {
      if (result.length >= maxTools) break;
      final name = item.declaration.name;
      if (!isValidToolName(name)) continue;
      if (!seenNames.add(name)) continue;

      final schemaBytes = utf8.encode(jsonEncode(item.declaration.toJson())).length;
      if (schemaBytes > maxSchemaBytes) continue;

      result.add(item);
    }

    return result;
  }

  /// Ensures a tool result map serialized as JSON never exceeds 256 KB.
  static Map<String, dynamic> enforceResultLimit(Map<String, dynamic> result) {
    final encoded = utf8.encode(jsonEncode(result));
    if (encoded.length <= maxResultBytes) {
      return result;
    }

    // Try truncating a string 'content' or 'text' field if present.
    final content = result['content'];
    if (content is String) {
      const reserve = 1024;
      final maxChars = (maxResultBytes - reserve).clamp(0, content.length);
      final truncated = <String, dynamic>{
        'content': content.substring(0, maxChars),
        'truncated': true,
        'original_bytes': encoded.length,
      };
      if (utf8.encode(jsonEncode(truncated)).length <= maxResultBytes) {
        return truncated;
      }
    }

    return {
      'error':
          'Tool result exceeded maximum allowed size of $maxResultBytes bytes (${encoded.length} bytes).',
    };
  }
}

ClientToolDeclaration makeClientToolDeclaration({
  required String name,
  required String description,
  required Map<String, dynamic> parameters,
}) {
  return ClientToolDeclaration(
    name: LocalToolsLimits.sanitizeToolName(name),
    description: description,
    parameters: parameters,
  );
}
