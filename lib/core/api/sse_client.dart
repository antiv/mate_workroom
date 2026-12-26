import 'dart:async';
import 'dart:convert';

import '../models/chat_models.dart';

/// A raw Server-Sent Event frame with optional `event:` name and `data:` body.
class SseFrame {
  const SseFrame({
    required this.data,
    this.event,
  });

  final String? event;
  final String data;
}

/// Parses an HTTP byte stream of Server-Sent Events (`event: ...\ndata: ...\n\n`)
/// into [SseFrame]s, ignoring `: alive` comment lines.
///
/// Uses a [StreamController] so cancelling the subscription immediately cancels
/// the underlying [byteStream] without waiting for the next network chunk.
Stream<SseFrame> parseRawSseByteStream(Stream<List<int>> byteStream) {
  final controller = StreamController<SseFrame>();
  final dataBuffer = StringBuffer();
  String? currentEvent;
  StreamSubscription<String>? lineSub;

  SseFrame? flushBuffer() {
    final eventName = currentEvent;
    currentEvent = null;
    if (dataBuffer.isEmpty) return null;
    final payload = dataBuffer.toString().trim();
    dataBuffer.clear();
    if (payload.isEmpty || payload == '[DONE]') {
      return null;
    }
    return SseFrame(event: eventName, data: payload);
  }

  controller.onListen = () {
    final lineStream = byteStream
        .transform(const Utf8Decoder(allowMalformed: true))
        .transform(const LineSplitter());

    lineSub = lineStream.listen(
      (line) {
        if (controller.isClosed) return;
        if (line.isEmpty) {
          final frame = flushBuffer();
          if (frame != null) {
            controller.add(frame);
          }
          return;
        }
        if (line.startsWith(':')) {
          // SSE comment / keep-alive (`: alive`)
          return;
        }
        if (line.startsWith('event:')) {
          final value = line.length > 6 && line[6] == ' '
              ? line.substring(7)
              : line.substring(6);
          currentEvent = value.trim();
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

/// Parses an HTTP byte stream of Server-Sent Events (`data: {...}\n\n`)
/// into typed [ChatEvent]s.
Stream<ChatEvent> parseSseByteStream(Stream<List<int>> byteStream) {
  return parseRawSseByteStream(byteStream).transform(
    StreamTransformer<SseFrame, ChatEvent>.fromHandlers(
      handleData: (frame, sink) {
        try {
          final decoded = jsonDecode(frame.data);
          if (decoded is Map<String, dynamic>) {
            sink.add(ChatEvent.fromJson(decoded));
          }
        } catch (_) {
          // Ignore malformed SSE frames.
        }
      },
    ),
  );
}
