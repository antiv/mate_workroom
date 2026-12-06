import 'dart:async';
import 'dart:convert';

import '../models/chat_models.dart';

/// Parses an HTTP byte stream of Server-Sent Events (`data: {...}\n\n`)
/// into typed [ChatEvent]s.
Stream<ChatEvent> parseSseByteStream(Stream<List<int>> byteStream) async* {
  final lineStream = byteStream
      .transform(const Utf8Decoder(allowMalformed: true))
      .transform(const LineSplitter());

  final dataBuffer = StringBuffer();

  ChatEvent? flushBuffer() {
    if (dataBuffer.isEmpty) return null;
    final payload = dataBuffer.toString().trim();
    dataBuffer.clear();
    if (payload.isEmpty || payload == '[DONE]') {
      return null;
    }
    try {
      final decoded = jsonDecode(payload);
      if (decoded is Map<String, dynamic>) {
        return ChatEvent.fromJson(decoded);
      }
    } catch (_) {
      // Ignore malformed SSE frames.
    }
    return null;
  }

  await for (final line in lineStream) {
    if (line.isEmpty) {
      final event = flushBuffer();
      if (event != null) {
        yield event;
      }
      continue;
    }
    if (line.startsWith(':')) {
      // SSE comment / keep-alive
      continue;
    }
    if (line.startsWith('data:')) {
      final value = line.length > 5 && line[5] == ' '
          ? line.substring(6)
          : line.substring(5);
      if (dataBuffer.isNotEmpty) {
        dataBuffer.write('\n');
      }
      dataBuffer.write(value);
    }
  }

  final trailing = flushBuffer();
  if (trailing != null) {
    yield trailing;
  }
}
