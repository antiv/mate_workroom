import 'dart:async';
import 'dart:convert';

import '../models/chat_models.dart';

/// Parses an HTTP byte stream of Server-Sent Events (`data: {...}\n\n`)
/// into typed [ChatEvent]s.
///
/// Uses a [StreamController] (rather than `async*`) so that cancelling the
/// returned subscription immediately cancels the underlying [byteStream]
/// without blocking on the next network chunk.
Stream<ChatEvent> parseSseByteStream(Stream<List<int>> byteStream) {
  final controller = StreamController<ChatEvent>();
  final dataBuffer = StringBuffer();
  StreamSubscription<String>? lineSub;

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

  controller.onListen = () {
    final lineStream = byteStream
        .transform(const Utf8Decoder(allowMalformed: true))
        .transform(const LineSplitter());

    lineSub = lineStream.listen(
      (line) {
        if (controller.isClosed) return;
        if (line.isEmpty) {
          final event = flushBuffer();
          if (event != null) {
            controller.add(event);
          }
          return;
        }
        if (line.startsWith(':')) {
          // SSE comment / keep-alive
          return;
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
      },
      onError: (Object error, StackTrace stackTrace) {
        if (!controller.isClosed) {
          controller.addError(error, stackTrace);
        }
      },
      onDone: () {
        if (!controller.isClosed) {
          final trailing = flushBuffer();
          if (trailing != null) {
            controller.add(trailing);
          }
          controller.close();
        }
      },
      cancelOnError: true,
    );
  };

  controller.onPause = () => lineSub?.pause();
  controller.onResume = () => lineSub?.resume();
  controller.onCancel = () {
    final sub = lineSub;
    lineSub = null;
    if (sub != null) {
      unawaited(sub.cancel().catchError((_) {}));
    }
  };

  return controller.stream;
}
