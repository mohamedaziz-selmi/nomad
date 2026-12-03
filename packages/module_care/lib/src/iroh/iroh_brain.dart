import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:nomad_core/nomad_core.dart';

/// One turn of a conversation with Iroh.
@immutable
sealed class Turn {
  const Turn();
}

class PersonSaid extends Turn {
  const PersonSaid(this.text);
  final String text;
}

class IrohSaid extends Turn {
  const IrohSaid(this.text, {this.calls = const []});
  final String text;
  final List<ToolCall> calls;
}

class ToolDone extends Turn {
  const ToolDone(this.call, this.result);
  final ToolCall call;
  final AssistantResult result;
}

@immutable
class ToolCall {
  const ToolCall({required this.id, required this.name, this.args = const {}});
  final String id;
  final String name;
  final Map<String, Object?> args;
}

/// What a brain decides next: say something, and/or use tools.
@immutable
class BrainReply {
  const BrainReply({this.text = '', this.calls = const []});
  final String text;
  final List<ToolCall> calls;
}

/// Something the brain can't get past right now.
class BrainUnavailable implements Exception {
  const BrainUnavailable(this.reason, {this.keyProblem = false});
  final String reason;

  /// The key is missing or refused: say so rather than retrying.
  final bool keyProblem;

  @override
  String toString() => reason;
}

abstract interface class IrohBrain {
  Future<BrainReply> next({required String system, required List<Turn> history, required List<AssistantTool> tools});
}

/// A free online model through an OpenAI-compatible chat-completions API
/// (Google Gemini or Groq): one client, two providers.
enum IrohProvider {
  /// The default: free, fast, and (per its terms) doesn't train on API data.
  groq(
    'Groq',
    'https://api.groq.com/openai/v1',
    'openai/gpt-oss-120b',
    'console.groq.com',
    'Groq says it does not use what you send to train models.',
    // The one Groq model that reads images (prescriptions).
    vision: 'qwen/qwen3.8-27b',
  ),

  /// Best with languages, but Google's free tier asks that nothing sensitive
  /// is sent: people may review it and it helps improve Google's products.
  gemini(
    'Google Gemini',
    'https://generativelanguage.googleapis.com/v1beta/openai',
    'gemini-3.8-flash',
    'aistudio.google.com',
    "On Google's free tier, people at Google may read what you send and use it to improve their products; Google asks that nothing sensitive (like medical details) is sent.",
  );

  const IrohProvider(this.label, this.baseUrl, this.defaultModel, this.keysAt, this.privacy, {this.vision});

  final String label;
  final String baseUrl;
  final String defaultModel;

  /// A model that reads images, when the default one doesn't.
  final String? vision;

  String get visionModel => vision ?? defaultModel;

  /// Where to create a free API key.
  final String keysAt;

  /// One honest sentence on what happens to what's sent (shown before consent).
  final String privacy;

  static IrohProvider parse(Object? name) => values.where((p) => p.name == name).firstOrNull ?? groq;
}

class OnlineBrain implements IrohBrain {
  OnlineBrain({
    required this.provider,
    required this.apiKey,
    String? model,
    http.Client? client,
    this.timeout = const Duration(seconds: 25),
    this.maxRetryWait = const Duration(seconds: 12),
  }) : model = model == null || model.isEmpty ? provider.defaultModel : model,
       _client = client ?? http.Client();

  final IrohProvider provider;
  final String apiKey;
  final String model;
  final Duration timeout;

  /// Longest "retry after" worth waiting for (beyond it: offline mind).
  final Duration maxRetryWait;
  final http.Client _client;

  @override
  Future<BrainReply> next({
    required String system,
    required List<Turn> history,
    required List<AssistantTool> tools,
  }) async {
    final messages = [
      {'role': 'system', 'content': system},
      for (final t in history) ..._message(t),
    ];
    Map<String, Object?> body({double temperature = 0.4}) => {
      'model': model,
      'messages': messages,
      if (tools.isNotEmpty) 'tools': [for (final t in tools) t.toSchema()],
      if (tools.isNotEmpty) 'tool_choice': 'auto',
      'temperature': temperature,
    };
    var res = await _post(body());
    // The provider checks each tool call against its declared parameters and
    // refuses one that doesn't fit (Groq: 400 "tool_use_failed", e.g. an
    // invented "frequency" field). Tell the model what was wrong; once.
    if (res.statusCode == 400 ? _toolRejection(res) : null case final why?) {
      messages.add({
        'role': 'system',
        'content':
            'Your last tool call was rejected: $why Call the tool again using only its declared parameters, '
            'with exactly those names (put extra details, like how often, in the closest field), or answer in words.',
      });
      res = await _post(body(temperature: 0.2));
    }
    // Free tiers cap tokens per minute: if the wait is short, wait and try once more.
    if (res.statusCode == 429) {
      final wait = _retryAfter(res);
      if (wait != null && wait <= maxRetryWait) {
        await Future<void>.delayed(wait);
        res = await _post(body());
      }
    }
    if (res.statusCode == 401 || res.statusCode == 403) {
      throw BrainUnavailable('${provider.label} refused the API key.', keyProblem: true);
    }
    if (res.statusCode == 429) throw BrainUnavailable('${provider.label} free limit reached for now.');
    if (res.statusCode >= 400) {
      final why = _toolRejection(res) ?? _errorMessage(res);
      throw BrainUnavailable(
        '${provider.label} answered with an error (${res.statusCode}${why == null ? '' : ': ${_short(why)}'}).',
      );
    }
    final json = jsonDecode(utf8.decode(res.bodyBytes)) as Map<String, Object?>;
    final message = ((json['choices'] as List<Object?>?)?.firstOrNull as Map<String, Object?>?)?['message'];
    if (message is! Map<String, Object?>) throw const BrainUnavailable('The online brain sent an empty answer.');
    return BrainReply(
      text: (message['content'] as String?)?.trim() ?? '',
      calls: [
        for (final (i, c) in ((message['tool_calls'] as List<Object?>?) ?? const []).indexed)
          if (c case {'function': final Map<String, Object?> f})
            ToolCall(id: (c['id'] as String?) ?? 'call_$i', name: '${f['name']}', args: _args(f['arguments'])),
      ],
    );
  }

  Future<http.Response> _post(Map<String, Object?> body) async {
    try {
      return await _client
          .post(
            Uri.parse('${provider.baseUrl}/chat/completions'),
            headers: {'Authorization': 'Bearer $apiKey', 'Content-Type': 'application/json'},
            body: jsonEncode(body),
          )
          .timeout(timeout);
    } on SocketException {
      throw const BrainUnavailable('No internet connection.');
    } on TimeoutException {
      throw const BrainUnavailable('The online brain took too long to answer.');
    } on http.ClientException {
      throw const BrainUnavailable('No internet connection.');
    }
  }

  /// Why the provider refused a tool call, if that's what this 400 is.
  static String? _toolRejection(http.Response res) {
    final m = _errorMessage(res);
    if (m == null) return null;
    final code = _errorField(res, 'code');
    final tool = code == 'tool_use_failed' || RegExp('tool call|function|tool_use', caseSensitive: false).hasMatch(m);
    return tool ? m : null;
  }

  static String? _errorMessage(http.Response res) => _errorField(res, 'message');

  static String? _errorField(http.Response res, String field) {
    try {
      final j = jsonDecode(utf8.decode(res.bodyBytes));
      final e = j is Map<String, Object?> ? j['error'] : null;
      final v = e is Map<String, Object?> ? e[field] : null;
      return v is String && v.trim().isNotEmpty ? v.trim() : null;
    } catch (_) {
      return null;
    }
  }

  static String _short(String s) => s.length > 140 ? '${s.substring(0, 140)}…' : s;

  /// `retry-after` in seconds (may be fractional), if the provider sent one.
  static Duration? _retryAfter(http.Response res) {
    final v = double.tryParse(res.headers['retry-after'] ?? '');
    return v == null || v < 0 ? null : Duration(milliseconds: (v * 1000).ceil());
  }

  static Map<String, Object?> _args(Object? raw) {
    if (raw is Map<String, Object?>) return raw;
    if (raw is String && raw.trim().isNotEmpty) {
      try {
        final v = jsonDecode(raw);
        if (v is Map<String, Object?>) return v;
      } on FormatException {
        return const {};
      }
    }
    return const {};
  }

  static List<Map<String, Object?>> _message(Turn t) => switch (t) {
    PersonSaid(:final text) => [
      {'role': 'user', 'content': text},
    ],
    IrohSaid(:final text, :final calls) => [
      {
        'role': 'assistant',
        'content': text,
        if (calls.isNotEmpty)
          'tool_calls': [
            for (final c in calls)
              {
                'id': c.id,
                'type': 'function',
                'function': {'name': c.name, 'arguments': jsonEncode(c.args)},
              },
          ],
      },
    ],
    ToolDone(:final call, :final result) => [
      {'role': 'tool', 'tool_call_id': call.id, 'content': result.ok ? result.summary : 'FAILED: ${result.summary}'},
    ],
  };
}
