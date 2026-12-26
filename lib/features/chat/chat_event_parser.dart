import 'package:path/path.dart' as p;

import '../../core/models/approval_models.dart';
import '../../core/models/chat_models.dart';
import 'chat_state.dart';

/// Formats ADK/LangGraph skill tool calls (`load_skill`, `load_skill_resource`,
/// `run_skill_script`) into concise user-facing badge labels.
String? formatSkillToolCall(FunctionCallPart fc) {
  final skillName = (fc.args['name'] ??
          fc.args['skill_name'] ??
          fc.args['skill'] ??
          '')
      .toString()
      .trim();
  if (fc.name == 'load_skill') {
    return skillName.isNotEmpty
        ? 'Used skill: $skillName'
        : 'Loaded agent skill';
  }
  if (fc.name == 'load_skill_resource') {
    final path =
        (fc.args['path'] ?? fc.args['file_path'] ?? '').toString().trim();
    final label = [
      if (skillName.isNotEmpty) skillName,
      if (path.isNotEmpty) path,
    ].join('/');
    return label.isNotEmpty
        ? 'Read skill resource: $label'
        : 'Read skill resource';
  }
  if (fc.name == 'run_skill_script') {
    final script =
        (fc.args['script'] ?? fc.args['path'] ?? '').toString().trim();
    final label = [
      if (skillName.isNotEmpty) skillName,
      if (script.isNotEmpty) script,
    ].join('/');
    return label.isNotEmpty
        ? 'Ran skill script: $label'
        : 'Ran skill script';
  }
  return null;
}

/// Parses an `adk_request_confirmation` call into [InlineApprovalData],
/// including `toolConfirmation.payload.mateAsk` and `toolConfirmation.hint`.
InlineApprovalData parseConfirmationCall(FunctionCallPart call) {
  final orig = call.args['originalFunctionCall'] ??
      call.args['original_function_call'];
  String toolName = call.name;
  Map<String, dynamic> toolArgs = call.args;
  if (orig is Map<String, dynamic>) {
    toolName = (orig['name'] as String?) ?? toolName;
    final a = orig['args'];
    if (a is Map<String, dynamic>) {
      toolArgs = a;
    }
  }

  String? askBy;
  String? askReason;
  var askUndecided = false;
  String? askHint;

  final toolConf =
      call.args['toolConfirmation'] ?? call.args['tool_confirmation'];
  if (toolConf is Map<String, dynamic>) {
    final rawHint = toolConf['hint'];
    if (rawHint is String && rawHint.trim().isNotEmpty) {
      askHint = rawHint.trim();
    }
    final payload = toolConf['payload'];
    if (payload is Map<String, dynamic>) {
      final mateAsk = payload['mateAsk'] ?? payload['mate_ask'];
      if (mateAsk is Map<String, dynamic>) {
        final rawBy = mateAsk['by'];
        if (rawBy is String && rawBy.trim().isNotEmpty) {
          askBy = rawBy.trim();
        }
        final rawReason = mateAsk['reason'];
        if (rawReason is String && rawReason.trim().isNotEmpty) {
          askReason = rawReason.trim();
        }
        askUndecided = mateAsk['undecided'] == true;
      }
    }
  }

  return InlineApprovalData(
    callId: call.id,
    toolName: toolName,
    toolArgs: toolArgs,
    status: 'pending',
    askBy: askBy,
    askReason: askReason,
    askUndecided: askUndecided,
    askHint: askHint,
  );
}

/// Converts persisted session [ChatEvent]s into displayable [ChatMessageItem]s.
List<ChatMessageItem> eventsToMessages(
  List<ChatEvent> events, {
  required String Function() nextId,
  Map<String, String> ratings = const {},
}) {
  // Track which confirmation call IDs already received a functionResponse.
  final resolvedConfirmations = <String, bool>{};
  for (final event in events) {
    for (final fr in event.functionResponses) {
      if (fr.name == 'adk_request_confirmation') {
        resolvedConfirmations[fr.id] = fr.response['confirmed'] == true;
      }
    }
  }

  final items = <ChatMessageItem>[];
  for (final event in events) {
    final artifacts = event.artifactDelta.entries
        .map((e) => ArtifactRef(name: e.key, version: e.value))
        .toList(growable: false);

    if (event.text.trim().isNotEmpty || artifacts.isNotEmpty) {
      final isOperator = event.isOperatorEvent;
      final isUser = !isOperator &&
          (event.role == 'user' || event.author == 'user');
      final msgId = event.id ?? nextId();
      items.add(
        ChatMessageItem(
          id: msgId,
          role: isOperator
              ? 'operator'
              : (isUser ? 'user' : 'model'),
          text: event.text,
          author: event.author,
          operatorName: event.operatorName,
          artifacts: artifacts,
          rating: ratings[msgId],
        ),
      );
    }
    for (final call in event.functionCalls) {
      if (call.name == 'adk_request_confirmation') {
        final parsed = parseConfirmationCall(call);
        final decided = resolvedConfirmations[call.id];
        items.add(
          ChatMessageItem(
            id: nextId(),
            role: 'approval',
            text: '',
            inlineApproval: decided == null
                ? parsed
                : parsed.copyWith(status: decided ? 'approved' : 'rejected'),
          ),
        );
      } else {
        final skillSummary = formatSkillToolCall(call);
        items.add(
          ChatMessageItem(
            id: nextId(),
            role: 'tool',
            text: skillSummary ?? 'Tool call `${call.name}`(${call.args})',
            isToolEvent: true,
            alwaysShowToolEvent: skillSummary != null,
          ),
        );
      }
    }
    for (final fr in event.functionResponses) {
      if (fr.name == 'local_write_file' ||
          fr.name == 'local_edit_file' ||
          fr.name == 'local_read_file') {
        final filePath = fr.response['path'];
        if (filePath is String &&
            filePath.isNotEmpty &&
            !fr.response.containsKey('error')) {
          final label = switch (fr.name) {
            'local_edit_file' => 'Edited',
            'local_write_file' =>
              fr.response['existed_before'] == true ? 'Modified' : 'Created',
            _ => 'Read',
          };
          items.add(
            ChatMessageItem(
              id: nextId(),
              role: 'tool',
              text: '$label ${p.basename(filePath)}',
              isToolEvent: true,
              localFilePath: filePath,
            ),
          );
        }
      }
    }
  }
  return items;
}

/// Picks the initial agent for a server using the naming convention:
/// 1. Saved/current [preferredName] if still available
/// 2. Showcase agent (`mate_desktop_showcase*`)
/// 3. Built-in desktop assistant (`desktop_assistant*` / `desktop_root`)
/// 4. First available agent
AgentInfo? pickDefaultAgent(
  List<AgentInfo> agents, {
  String? preferredName,
}) {
  if (agents.isEmpty) return null;
  if (preferredName != null && preferredName.isNotEmpty) {
    for (final a in agents) {
      if (a.name == preferredName) return a;
    }
  }
  for (final a in agents) {
    final lower = a.name.toLowerCase();
    if (lower == 'mate_desktop_showcase' ||
        lower.startsWith('mate_desktop_showcase_') ||
        lower == 'showcase_root') {
      return a;
    }
  }
  for (final a in agents) {
    final lower = a.name.toLowerCase();
    if (lower.startsWith('desktop_assistant') || lower == 'desktop_root') {
      return a;
    }
  }
  return agents.first;
}
