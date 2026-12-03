import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import 'iroh_brain.dart';

/// One medicine read off a prescription.
@immutable
class PrescribedMedicine {
  const PrescribedMedicine({
    required this.name,
    this.ingredient,
    this.strength,
    this.dose,
    this.howOften,
    this.duration,
    this.reason,
    this.unsure = false,
  });

  /// As written (often a brand: "Doliprane").
  final String name;

  /// International name of the active ingredient ("paracetamol"), when known.
  final String? ingredient;

  /// "500 mg"
  final String? strength;

  /// How much each time: "1 tablet", "2 puffs".
  final String? dose;

  /// "3 times a day", "every 8 hours", "when needed".
  final String? howOften;

  /// "7 days"
  final String? duration;
  final String? reason;

  /// Part of it was hard to read: shown for checking, not ticked by default.
  final bool unsure;

  /// For the medicine's "Dose" field: "500 mg, 1 tablet".
  String? get doseLine => _join([strength, dose], ', ');

  /// For its "When" field: "3 times a day, for 7 days".
  String? get scheduleLine => _join([howOften, if (duration case final d?) 'for $d'], ', ');

  static String? _join(List<String?> parts, String sep) {
    final p = parts.whereType<String>().where((s) => s.trim().isNotEmpty).toList();
    return p.isEmpty ? null : p.join(sep);
  }
}

/// What a prescription photo said.
@immutable
class PrescriptionReading {
  const PrescriptionReading({required this.medicines, this.isPrescription = true, this.doctor, this.date, this.note});

  final List<PrescribedMedicine> medicines;

  /// False: the photo doesn't look like a prescription (or a medicine box).
  final bool isPrescription;
  final String? doctor;
  final String? date;

  /// Anything worth saying ("the second line is cut off").
  final String? note;
}

class PrescriptionError implements Exception {
  const PrescriptionError(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Reads a photo of a prescription (or a medicine box) with the provider's
/// vision model: each medicine as written, its active ingredient, strength,
/// dose, how often and for how long. Nothing is guessed: anything hard to read
/// is flagged for the person to check. One request per photo.
class PrescriptionReader {
  PrescriptionReader({
    required this.provider,
    required this.apiKey,
    http.Client? client,
    this.timeout = const Duration(seconds: 45),
    this.maxWait = const Duration(seconds: 20),
  }) : _client = client ?? http.Client();

  final IrohProvider provider;
  final String apiKey;
  final Duration timeout;

  /// Longest per-minute-limit wait worth sitting through.
  final Duration maxWait;
  final http.Client _client;

  /// "Please try again in 2.66s" (Groq says it in the message too).
  static double? _waitFromMessage(String body) {
    final m = RegExp(r'try again in ([0-9.]+)s').firstMatch(body);
    return m == null ? null : double.tryParse(m[1]!);
  }

  static const instructions = '''
You read photos of medical prescriptions and medicine boxes for a travel health app. Reply with JSON only, in this shape:
{"is_prescription": true, "doctor": null, "date": null, "note": null, "medicines": [{"name": "", "ingredient": null, "strength": null, "dose": null, "how_often": null, "duration": null, "reason": null, "unsure": false}]}
- Prescriptions may be in any language. Keep "name" as written; write every other field in English (translate "3 fois par jour" to "3 times a day", "comprimé" to "tablet", "bouffées" to "puffs", "jours" to "days").
- name: only the medicine's name as written, without strength or form (e.g. "Doliprane", not "DOLIPRANE 1000 mg, comprimés"); often a brand name.
- ingredient: the international name of the active ingredient in English (e.g. "paracetamol" for Doliprane), only if you are sure; else null.
- strength: e.g. "500 mg". dose: how much each time, e.g. "1 tablet", "2 puffs".
- how_often and duration: in plain English, e.g. "3 times a day", "every 8 hours", "when needed"; "7 days".
- reason: only if written.
- unsure: true when any part of that medicine is hard to read. Never invent a medicine or a number you cannot read; copy what you see and mark it unsure.
- date as YYYY-MM-DD if written. note: one short sentence if something matters (e.g. "part of the page is cut off"), else null.
- If the photo is not a prescription or a medicine box: {"is_prescription": false, "medicines": []}.''';

  Future<PrescriptionReading> read(Uint8List jpeg) async {
    final body = jsonEncode({
      'model': provider.visionModel,
      'temperature': 0.1,
      'max_tokens': 1500,
      'response_format': {'type': 'json_object'},
      'messages': [
        {'role': 'system', 'content': instructions},
        {
          'role': 'user',
          'content': [
            {'type': 'text', 'text': 'Read this.'},
            {
              'type': 'image_url',
              'image_url': {'url': 'data:image/jpeg;base64,${base64Encode(jpeg)}'},
            },
          ],
        },
      ],
    });
    Future<http.Response> post() => _client
        .post(
          Uri.parse('${provider.baseUrl}/chat/completions'),
          headers: {'Authorization': 'Bearer $apiKey', 'Content-Type': 'application/json'},
          body: body,
        )
        .timeout(timeout);
    http.Response res;
    try {
      res = await post();
      // One photo is ~2,500 tokens and the free tier allows ~7,000 a minute:
      // a second reading soon after may have to wait a few seconds.
      if (res.statusCode == 429) {
        final wait = double.tryParse(res.headers['retry-after'] ?? '') ?? _waitFromMessage(res.body);
        if (wait != null && wait <= maxWait.inSeconds) {
          await Future<void>.delayed(Duration(milliseconds: (wait * 1000).ceil() + 300));
          res = await post();
        }
      }
    } on TimeoutException {
      throw const PrescriptionError('Reading took too long. Try again, or with a smaller, sharper photo.');
    } on SocketException {
      throw const PrescriptionError('No internet connection: reading a prescription needs it.');
    } on http.ClientException {
      throw const PrescriptionError('No internet connection: reading a prescription needs it.');
    }
    if (res.statusCode == 401 || res.statusCode == 403) {
      throw PrescriptionError('${provider.label} refused the key.');
    }
    if (res.statusCode == 429) {
      throw PrescriptionError('${provider.label} limit reached for now. Try again in a minute.');
    }
    if (res.statusCode >= 400) throw PrescriptionError('${provider.label} could not read it (${res.statusCode}).');
    final content = _content(res);
    if (content == null) throw const PrescriptionError('The answer was empty. Try again.');
    return parse(content);
  }

  static String? _content(http.Response res) {
    try {
      final j = jsonDecode(utf8.decode(res.bodyBytes)) as Map<String, Object?>;
      final m = ((j['choices'] as List<Object?>?)?.firstOrNull as Map<String, Object?>?)?['message'];
      return m is Map<String, Object?> ? m['content'] as String? : null;
    } catch (_) {
      return null;
    }
  }

  /// "DOLIPRANE" → "Doliprane" (prescriptions often shout); "Ventolin HFA" stays.
  static String _tidy(String name) {
    final letters = name.replaceAll(RegExp(r'[^A-Za-zÀ-ÿ]'), '');
    if (letters.length < 4 || letters != letters.toUpperCase()) return name;
    return name
        .split(' ')
        .map((w) => w.length < 2 || RegExp(r'\d').hasMatch(w) ? w : w[0] + w.substring(1).toLowerCase())
        .join(' ');
  }

  /// The model's JSON (tolerates a ```json fence or text around it).
  @visibleForTesting
  static PrescriptionReading parse(String content) {
    final start = content.indexOf('{'), end = content.lastIndexOf('}');
    if (start < 0 || end <= start) throw const PrescriptionError('The answer could not be understood. Try again.');
    final Object? j;
    try {
      j = jsonDecode(content.substring(start, end + 1));
    } on FormatException {
      throw const PrescriptionError('The answer could not be understood. Try again.');
    }
    if (j is! Map<String, Object?>) throw const PrescriptionError('The answer could not be understood. Try again.');
    String? text(Object? v) => v is String && v.trim().isNotEmpty && v.trim().toLowerCase() != 'null' ? v.trim() : null;
    return PrescriptionReading(
      isPrescription: j['is_prescription'] != false,
      doctor: text(j['doctor']),
      date: text(j['date']),
      note: text(j['note']),
      medicines: [
        for (final m in (j['medicines'] as List<Object?>? ?? const []).whereType<Map<String, Object?>>())
          if (text(m['name']) case final name?)
            PrescribedMedicine(
              name: _tidy(name),
              ingredient: text(m['ingredient']),
              strength: text(m['strength']),
              dose: text(m['dose']),
              howOften: text(m['how_often']),
              duration: text(m['duration']),
              reason: text(m['reason']),
              unsure: m['unsure'] == true,
            ),
      ],
    );
  }
}
