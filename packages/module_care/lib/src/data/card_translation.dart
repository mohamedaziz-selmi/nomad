import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../iroh/iroh_brain.dart';
import 'care_models.dart';

/// A language the medical card can be prepared in, with its fixed labels
/// (offline: only the person's own entries need translating).
@immutable
class CardLanguage {
  const CardLanguage(
    this.code,
    this.english,
    this.native, {
    required this.title,
    required this.blood,
    required this.allergies,
    required this.conditions,
    required this.medicines,
    required this.note,
    required this.contact,
    required this.none,
    required this.pharmacy,
    required this.scan,
  });

  final String code;
  final String english;

  /// Its own name: "Português".
  final String native;
  final String title, blood, allergies, conditions, medicines, note, contact, none;

  /// What a pharmacy is called there (on the sign).
  final String pharmacy;

  /// Under the lock screen's QR code: "Scan for the full card".
  final String scan;

  static CardLanguage? byCode(String? code) => all.where((l) => l.code == code).firstOrNull;

  /// "Portuguese", "português", "pt" → Portuguese.
  static CardLanguage? named(String? name) {
    final n = name?.trim().toLowerCase();
    if (n == null || n.isEmpty) return null;
    return all.where((l) => l.code == n || l.english.toLowerCase() == n || l.native.toLowerCase() == n).firstOrNull;
  }

  /// The language a responder most likely reads in [country] (ISO 3166 alpha-2).
  static CardLanguage? forCountry(String? country) => byCode(_countries[country?.toUpperCase()]);

  static const all = <CardLanguage>[
    CardLanguage(
      'pt',
      'Portuguese',
      'Português',
      title: 'Cartão médico',
      blood: 'Tipo sanguíneo',
      allergies: 'Alergias',
      conditions: 'Doenças',
      medicines: 'Medicamentos',
      note: 'Nota',
      contact: 'Contacto de emergência',
      none: 'Nenhuma conhecida',
      pharmacy: 'Farmácia',
      scan: 'Ler para o cartão completo',
    ),
    CardLanguage(
      'es',
      'Spanish',
      'Español',
      title: 'Tarjeta médica',
      blood: 'Grupo sanguíneo',
      allergies: 'Alergias',
      conditions: 'Enfermedades',
      medicines: 'Medicamentos',
      note: 'Nota',
      contact: 'Contacto de emergencia',
      none: 'Ninguna conocida',
      pharmacy: 'Farmacia',
      scan: 'Escanear para la tarjeta completa',
    ),
    CardLanguage(
      'it',
      'Italian',
      'Italiano',
      title: 'Scheda medica',
      blood: 'Gruppo sanguigno',
      allergies: 'Allergie',
      conditions: 'Patologie',
      medicines: 'Farmaci',
      note: 'Nota',
      contact: 'Contatto di emergenza',
      none: 'Nessuna nota',
      pharmacy: 'Farmacia',
      scan: 'Scansiona per la scheda completa',
    ),
    CardLanguage(
      'de',
      'German',
      'Deutsch',
      title: 'Medizinischer Notfallausweis',
      blood: 'Blutgruppe',
      allergies: 'Allergien',
      conditions: 'Erkrankungen',
      medicines: 'Medikamente',
      note: 'Hinweis',
      contact: 'Notfallkontakt',
      none: 'Keine bekannt',
      pharmacy: 'Apotheke',
      scan: 'Scannen für die ganze Karte',
    ),
    CardLanguage(
      'fr',
      'French',
      'Français',
      title: 'Carte médicale',
      blood: 'Groupe sanguin',
      allergies: 'Allergies',
      conditions: 'Maladies',
      medicines: 'Médicaments',
      note: 'Remarque',
      contact: "Contact d'urgence",
      none: 'Aucune connue',
      pharmacy: 'Pharmacie',
      scan: 'Scanner pour la carte complète',
    ),
    CardLanguage(
      'nl',
      'Dutch',
      'Nederlands',
      title: 'Medische kaart',
      blood: 'Bloedgroep',
      allergies: 'Allergieën',
      conditions: 'Aandoeningen',
      medicines: 'Medicijnen',
      note: 'Opmerking',
      contact: 'Contactpersoon bij nood',
      none: 'Geen bekend',
      pharmacy: 'Apotheek',
      scan: 'Scan voor de volledige kaart',
    ),
    CardLanguage(
      'el',
      'Greek',
      'Ελληνικά',
      title: 'Ιατρική κάρτα',
      blood: 'Ομάδα αίματος',
      allergies: 'Αλλεργίες',
      conditions: 'Παθήσεις',
      medicines: 'Φάρμακα',
      note: 'Σημείωση',
      contact: 'Επαφή έκτακτης ανάγκης',
      none: 'Καμία γνωστή',
      pharmacy: 'Φαρμακείο',
      scan: 'Σαρώστε για όλη την κάρτα',
    ),
    CardLanguage(
      'tr',
      'Turkish',
      'Türkçe',
      title: 'Tıbbi kart',
      blood: 'Kan grubu',
      allergies: 'Alerjiler',
      conditions: 'Hastalıklar',
      medicines: 'İlaçlar',
      note: 'Not',
      contact: 'Acil durum kişisi',
      none: 'Bilinen yok',
      pharmacy: 'Eczane',
      scan: 'Kartın tamamı için tarayın',
    ),
    CardLanguage(
      'ar',
      'Arabic',
      'العربية',
      title: 'البطاقة الطبية',
      blood: 'فصيلة الدم',
      allergies: 'الحساسية',
      conditions: 'الأمراض',
      medicines: 'الأدوية',
      note: 'ملاحظة',
      contact: 'جهة الاتصال في حالات الطوارئ',
      none: 'لا يوجد',
      pharmacy: 'صيدلية',
      scan: 'امسح الرمز للبطاقة الكاملة',
    ),
    CardLanguage(
      'ja',
      'Japanese',
      '日本語',
      title: '医療カード',
      blood: '血液型',
      allergies: 'アレルギー',
      conditions: '持病',
      medicines: '服用中の薬',
      note: 'メモ',
      contact: '緊急連絡先',
      none: 'なし',
      pharmacy: '薬局',
      scan: 'スキャンで全情報',
    ),
    CardLanguage(
      'zh',
      'Chinese',
      '中文',
      title: '医疗卡',
      blood: '血型',
      allergies: '过敏',
      conditions: '疾病',
      medicines: '药物',
      note: '备注',
      contact: '紧急联系人',
      none: '无',
      pharmacy: '药店',
      scan: '扫码查看完整卡片',
    ),
    CardLanguage(
      'en',
      'English',
      'English',
      title: 'Medical card',
      blood: 'Blood type',
      allergies: 'Allergies',
      conditions: 'Conditions',
      medicines: 'Medicines',
      note: 'Note',
      contact: 'Emergency contact',
      none: 'None known',
      pharmacy: 'Pharmacy',
      scan: 'Scan for the full card',
    ),
  ];

  static final _countries = <String, String>{
    for (final c in ['PT', 'BR', 'AO', 'MZ', 'CV']) c: 'pt',
    for (final c in [
      'ES',
      'MX',
      'AR',
      'CO',
      'CL',
      'PE',
      'VE',
      'UY',
      'EC',
      'BO',
      'PY',
      'CR',
      'PA',
      'DO',
      'GT',
      'HN',
      'SV',
      'NI',
      'CU',
    ])
      c: 'es',
    for (final c in ['IT', 'SM', 'VA']) c: 'it',
    for (final c in ['DE', 'AT', 'LI', 'CH']) c: 'de',
    for (final c in ['FR', 'BE', 'LU', 'MC', 'SN', 'CI']) c: 'fr',
    for (final c in ['NL', 'SR']) c: 'nl',
    for (final c in ['GR', 'CY']) c: 'el',
    'TR': 'tr',
    for (final c in ['TN', 'MA', 'DZ', 'EG', 'SA', 'AE', 'JO', 'LB', 'QA', 'KW', 'OM', 'BH', 'IQ', 'LY']) c: 'ar',
    'JP': 'ja',
    for (final c in ['CN', 'TW', 'HK', 'SG']) c: 'zh',
    for (final c in ['GB', 'US', 'IE', 'AU', 'NZ', 'CA']) c: 'en',
  };
}

/// One person's card in one language: each of their entries (as written in
/// Care) → its translation. Stored on the phone, so it works offline later.
@immutable
class CardTranslation {
  const CardTranslation({required this.userId, required this.lang, required this.values, required this.updatedAt});

  final String userId;
  final String lang;
  final Map<String, String> values;
  final DateTime updatedAt;

  CardLanguage get language => CardLanguage.byCode(lang)!;

  String of(String source) => values[source] ?? source;

  /// Entries added to the card since it was translated.
  int missing(CareRecord r) => sourcesOf(r).where((s) => !values.containsKey(s.text)).length;
}

/// An entry to translate, with what helps get it right.
@immutable
class CardSource {
  const CardSource(this.text, {this.kind = 'entry', this.ingredient});

  final String text;

  /// allergy, condition, medicine, note.
  final String kind;
  final String? ingredient;
}

/// Everything on the card that's written by the person (labels are fixed).
List<CardSource> sourcesOf(CareRecord r) => [
  for (final a in r.allergies) CardSource(a.line, kind: 'allergy'),
  for (final c in r.conditions) CardSource(c.name, kind: 'condition'),
  for (final m in r.medications) CardSource(m.line, kind: 'medicine', ingredient: m.ingredient),
  if (r.basics.notes case final n?) CardSource(n, kind: 'note'),
];

class TranslationError implements Exception {
  const TranslationError(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Translates a card's entries with the online model, in one request, for a
/// doctor or paramedic: medicine brand names stay, with the ingredient's local
/// name beside them (brands differ between countries; ingredients don't).
class CardTranslator {
  CardTranslator({required this.provider, required this.apiKey, http.Client? client})
    : _client = client ?? http.Client();

  final IrohProvider provider;
  final String apiKey;
  final http.Client _client;

  Future<Map<String, String>> translate(List<CardSource> sources, CardLanguage to) async {
    if (sources.isEmpty) return const {};
    final items = [
      for (final (i, s) in sources.indexed) {'id': '$i', 'kind': s.kind, 'text': s.text, 'ingredient': ?s.ingredient},
    ];
    final body = jsonEncode({
      'model': provider.defaultModel,
      'temperature': 0.1,
      'response_format': {'type': 'json_object'},
      'messages': [
        {
          'role': 'system',
          'content':
              'You translate a traveller\'s medical card into ${to.english} for a doctor or paramedic. '
              'Reply with JSON only: {"translations": {"<id>": "<translation>"}} with every id. '
              'Use the medical terms a ${to.english}-speaking clinician uses. Keep medicine brand names as written; '
              'when an ingredient is given, add its ${to.english} name in parentheses after the brand. Keep numbers and units. '
              'Do not add anything that is not in the text.',
        },
        {'role': 'user', 'content': jsonEncode(items)},
      ],
    });
    http.Response res;
    try {
      res = await _client
          .post(
            Uri.parse('${provider.baseUrl}/chat/completions'),
            headers: {'Authorization': 'Bearer $apiKey', 'Content-Type': 'application/json'},
            body: body,
          )
          .timeout(const Duration(seconds: 40));
    } on TimeoutException {
      throw const TranslationError('Translating took too long. Try again.');
    } on SocketException {
      throw const TranslationError('No internet connection: preparing the card needs it once.');
    } on http.ClientException {
      throw const TranslationError('No internet connection: preparing the card needs it once.');
    }
    if (res.statusCode == 429) {
      throw TranslationError('${provider.label} limit reached for now. Try again in a minute.');
    }
    if (res.statusCode >= 400) throw TranslationError('${provider.label} could not translate it (${res.statusCode}).');
    final out = parse(res.body, sources);
    if (out.isEmpty) throw const TranslationError('The translation came back empty. Try again.');
    return out;
  }

  /// id → translation, back to source text → translation.
  @visibleForTesting
  static Map<String, String> parse(String responseBody, List<CardSource> sources) {
    try {
      final j = jsonDecode(responseBody) as Map<String, Object?>;
      final content =
          (((j['choices'] as List<Object?>).first as Map<String, Object?>)['message']
                  as Map<String, Object?>)['content']
              as String;
      final start = content.indexOf('{'), end = content.lastIndexOf('}');
      final t = (jsonDecode(content.substring(start, end + 1)) as Map<String, Object?>)['translations'];
      if (t is! Map<String, Object?>) return const {};
      return {
        for (final (i, s) in sources.indexed)
          if (t['$i'] case final String v when v.trim().isNotEmpty) s.text: v.trim(),
      };
    } catch (_) {
      return const {};
    }
  }
}
