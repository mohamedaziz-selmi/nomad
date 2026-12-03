import 'package:flutter/foundation.dart';
import 'package:phone_numbers_parser/phone_numbers_parser.dart';

/// One country or territory: ISO 3166-1 alpha-2 code, English name, the
/// nationality adjective, and whether it issues its own passports.
///
/// The single country list for all of NOMAD (nationality, issuing country,
/// destinations, phone dialing codes). Dialing codes come from the phone
/// metadata (libphonenumber data via `phone_numbers_parser`), keyed by the
/// same ISO codes, so the two can never disagree.
@immutable
class Country {
  const Country(this.iso, this.name, this.nationality, {this.state = true});

  /// Upper-case ISO 3166-1 alpha-2, e.g. `TN`. Stored in the database.
  final String iso;
  final String name;

  /// e.g. "Tunisian". For territories, the commonly used local adjective.
  final String nationality;

  /// A state that issues its own passports and nationality (the nationality
  /// list shows these only). Territories are still listed for phones and
  /// destinations.
  final bool state;

  /// The emoji flag from the two regional-indicator letters.
  String get flag => String.fromCharCodes(iso.codeUnits.map((c) => 0x1F1E6 + c - 0x41));

  IsoCode? get _isoCode => IsoCode.values.where((c) => c.name == iso).firstOrNull;

  /// International dialing code without "+", e.g. `216`; empty if unknown.
  String get dialCode {
    final code = _isoCode;
    return code == null ? '' : PhoneNumber(isoCode: code, nsn: '').countryCode;
  }

  /// Matches a search on the name, nationality, ISO code or dialing code.
  bool matches(String query) {
    final q = query.trim().toLowerCase().replaceFirst('+', '');
    if (q.isEmpty) return true;
    return name.toLowerCase().contains(q) ||
        nationality.toLowerCase().contains(q) ||
        iso.toLowerCase() == q ||
        dialCode.startsWith(q);
  }

  @override
  bool operator ==(Object other) => other is Country && other.iso == iso;

  @override
  int get hashCode => iso.hashCode;

  @override
  String toString() => '$name ($iso)';
}

abstract final class Countries {
  /// Every country and territory, sorted by English name.
  static final List<Country> all = List.unmodifiable(
    <Country>[..._data]..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase())),
  );

  /// Countries with their own nationality (for nationality pickers).
  static final List<Country> states = List.unmodifiable(all.where((c) => c.state));

  static final Map<String, Country> _byIso = {for (final c in _data) c.iso: c};

  /// By ISO code (any case); null if unknown.
  static Country? byIso(String? iso) => iso == null ? null : _byIso[iso.trim().toUpperCase()];

  /// Finds a country from a stored value that may be an ISO code, a name or a
  /// nationality typed in older versions ("Tunisian", "tunisia").
  static Country? lookup(String? value) {
    final v = value?.trim();
    if (v == null || v.isEmpty) return null;
    final iso = byIso(v);
    if (iso != null) return iso;
    final lower = v.toLowerCase();
    return _data.where((c) => c.name.toLowerCase() == lower || c.nationality.toLowerCase() == lower).firstOrNull;
  }

  static List<Country> search(String query, {bool statesOnly = false}) =>
      [for (final c in statesOnly ? states : all) if (c.matches(query)) c];

  // ISO 3166-1 alpha-2 regions known to the phone metadata, plus Kosovo (XK).
  static const _data = <Country>[
    Country('AC', 'Ascension Island', 'Saint Helenian', state: false),
    Country('AD', 'Andorra', 'Andorran'),
    Country('AE', 'United Arab Emirates', 'Emirati'),
    Country('AF', 'Afghanistan', 'Afghan'),
    Country('AG', 'Antigua and Barbuda', 'Antiguan or Barbudan'),
    Country('AI', 'Anguilla', 'Anguillan', state: false),
    Country('AL', 'Albania', 'Albanian'),
    Country('AM', 'Armenia', 'Armenian'),
    Country('AO', 'Angola', 'Angolan'),
    Country('AR', 'Argentina', 'Argentine'),
    Country('AS', 'American Samoa', 'American Samoan', state: false),
    Country('AT', 'Austria', 'Austrian'),
    Country('AU', 'Australia', 'Australian'),
    Country('AW', 'Aruba', 'Aruban', state: false),
    Country('AX', 'Åland Islands', 'Ålandish', state: false),
    Country('AZ', 'Azerbaijan', 'Azerbaijani'),
    Country('BA', 'Bosnia and Herzegovina', 'Bosnian or Herzegovinian'),
    Country('BB', 'Barbados', 'Barbadian'),
    Country('BD', 'Bangladesh', 'Bangladeshi'),
    Country('BE', 'Belgium', 'Belgian'),
    Country('BF', 'Burkina Faso', 'Burkinabè'),
    Country('BG', 'Bulgaria', 'Bulgarian'),
    Country('BH', 'Bahrain', 'Bahraini'),
    Country('BI', 'Burundi', 'Burundian'),
    Country('BJ', 'Benin', 'Beninese'),
    Country('BL', 'Saint Barthélemy', 'Barthélemois', state: false),
    Country('BM', 'Bermuda', 'Bermudian', state: false),
    Country('BN', 'Brunei', 'Bruneian'),
    Country('BO', 'Bolivia', 'Bolivian'),
    Country('BQ', 'Caribbean Netherlands', 'Dutch Caribbean', state: false),
    Country('BR', 'Brazil', 'Brazilian'),
    Country('BS', 'Bahamas', 'Bahamian'),
    Country('BT', 'Bhutan', 'Bhutanese'),
    Country('BW', 'Botswana', 'Motswana'),
    Country('BY', 'Belarus', 'Belarusian'),
    Country('BZ', 'Belize', 'Belizean'),
    Country('CA', 'Canada', 'Canadian'),
    Country('CC', 'Cocos (Keeling) Islands', 'Cocos Islander', state: false),
    Country('CD', 'Democratic Republic of the Congo', 'Congolese (DRC)'),
    Country('CF', 'Central African Republic', 'Central African'),
    Country('CG', 'Republic of the Congo', 'Congolese (Republic)'),
    Country('CH', 'Switzerland', 'Swiss'),
    Country('CI', 'Côte d’Ivoire', 'Ivorian'),
    Country('CK', 'Cook Islands', 'Cook Islander', state: false),
    Country('CL', 'Chile', 'Chilean'),
    Country('CM', 'Cameroon', 'Cameroonian'),
    Country('CN', 'China', 'Chinese'),
    Country('CO', 'Colombia', 'Colombian'),
    Country('CR', 'Costa Rica', 'Costa Rican'),
    Country('CU', 'Cuba', 'Cuban'),
    Country('CV', 'Cabo Verde', 'Cabo Verdean'),
    Country('CW', 'Curaçao', 'Curaçaoan', state: false),
    Country('CX', 'Christmas Island', 'Christmas Islander', state: false),
    Country('CY', 'Cyprus', 'Cypriot'),
    Country('CZ', 'Czechia', 'Czech'),
    Country('DE', 'Germany', 'German'),
    Country('DJ', 'Djibouti', 'Djiboutian'),
    Country('DK', 'Denmark', 'Danish'),
    Country('DM', 'Dominica', 'Dominican (Dominica)'),
    Country('DO', 'Dominican Republic', 'Dominican (Dominican Republic)'),
    Country('DZ', 'Algeria', 'Algerian'),
    Country('EC', 'Ecuador', 'Ecuadorian'),
    Country('EE', 'Estonia', 'Estonian'),
    Country('EG', 'Egypt', 'Egyptian'),
    Country('EH', 'Western Sahara', 'Sahrawi', state: false),
    Country('ER', 'Eritrea', 'Eritrean'),
    Country('ES', 'Spain', 'Spanish'),
    Country('ET', 'Ethiopia', 'Ethiopian'),
    Country('FI', 'Finland', 'Finnish'),
    Country('FJ', 'Fiji', 'Fijian'),
    Country('FK', 'Falkland Islands', 'Falkland Islander', state: false),
    Country('FM', 'Micronesia', 'Micronesian'),
    Country('FO', 'Faroe Islands', 'Faroese', state: false),
    Country('FR', 'France', 'French'),
    Country('GA', 'Gabon', 'Gabonese'),
    Country('GB', 'United Kingdom', 'British'),
    Country('GD', 'Grenada', 'Grenadian'),
    Country('GE', 'Georgia', 'Georgian'),
    Country('GF', 'French Guiana', 'French Guianese', state: false),
    Country('GG', 'Guernsey', 'Channel Islander', state: false),
    Country('GH', 'Ghana', 'Ghanaian'),
    Country('GI', 'Gibraltar', 'Gibraltarian', state: false),
    Country('GL', 'Greenland', 'Greenlandic', state: false),
    Country('GM', 'Gambia', 'Gambian'),
    Country('GN', 'Guinea', 'Guinean'),
    Country('GP', 'Guadeloupe', 'Guadeloupean', state: false),
    Country('GQ', 'Equatorial Guinea', 'Equatorial Guinean'),
    Country('GR', 'Greece', 'Greek'),
    Country('GT', 'Guatemala', 'Guatemalan'),
    Country('GU', 'Guam', 'Guamanian', state: false),
    Country('GW', 'Guinea-Bissau', 'Bissau-Guinean'),
    Country('GY', 'Guyana', 'Guyanese'),
    Country('HK', 'Hong Kong', 'Hong Konger', state: false),
    Country('HN', 'Honduras', 'Honduran'),
    Country('HR', 'Croatia', 'Croatian'),
    Country('HT', 'Haiti', 'Haitian'),
    Country('HU', 'Hungary', 'Hungarian'),
    Country('ID', 'Indonesia', 'Indonesian'),
    Country('IE', 'Ireland', 'Irish'),
    Country('IL', 'Israel', 'Israeli'),
    Country('IM', 'Isle of Man', 'Manx', state: false),
    Country('IN', 'India', 'Indian'),
    Country('IO', 'British Indian Ocean Territory', 'British (BIOT)', state: false),
    Country('IQ', 'Iraq', 'Iraqi'),
    Country('IR', 'Iran', 'Iranian'),
    Country('IS', 'Iceland', 'Icelandic'),
    Country('IT', 'Italy', 'Italian'),
    Country('JE', 'Jersey', 'Channel Islander', state: false),
    Country('JM', 'Jamaica', 'Jamaican'),
    Country('JO', 'Jordan', 'Jordanian'),
    Country('JP', 'Japan', 'Japanese'),
    Country('KE', 'Kenya', 'Kenyan'),
    Country('KG', 'Kyrgyzstan', 'Kyrgyz'),
    Country('KH', 'Cambodia', 'Cambodian'),
    Country('KI', 'Kiribati', 'I-Kiribati'),
    Country('KM', 'Comoros', 'Comoran'),
    Country('KN', 'Saint Kitts and Nevis', 'Kittitian or Nevisian'),
    Country('KP', 'North Korea', 'North Korean'),
    Country('KR', 'South Korea', 'South Korean'),
    Country('KW', 'Kuwait', 'Kuwaiti'),
    Country('KY', 'Cayman Islands', 'Caymanian', state: false),
    Country('KZ', 'Kazakhstan', 'Kazakhstani'),
    Country('LA', 'Laos', 'Lao'),
    Country('LB', 'Lebanon', 'Lebanese'),
    Country('LC', 'Saint Lucia', 'Saint Lucian'),
    Country('LI', 'Liechtenstein', 'Liechtensteiner'),
    Country('LK', 'Sri Lanka', 'Sri Lankan'),
    Country('LR', 'Liberia', 'Liberian'),
    Country('LS', 'Lesotho', 'Mosotho'),
    Country('LT', 'Lithuania', 'Lithuanian'),
    Country('LU', 'Luxembourg', 'Luxembourgish'),
    Country('LV', 'Latvia', 'Latvian'),
    Country('LY', 'Libya', 'Libyan'),
    Country('MA', 'Morocco', 'Moroccan'),
    Country('MC', 'Monaco', 'Monégasque'),
    Country('MD', 'Moldova', 'Moldovan'),
    Country('ME', 'Montenegro', 'Montenegrin'),
    Country('MF', 'Saint Martin (French part)', 'Saint-Martinoise', state: false),
    Country('MG', 'Madagascar', 'Malagasy'),
    Country('MH', 'Marshall Islands', 'Marshallese'),
    Country('MK', 'North Macedonia', 'Macedonian'),
    Country('ML', 'Mali', 'Malian'),
    Country('MM', 'Myanmar', 'Burmese'),
    Country('MN', 'Mongolia', 'Mongolian'),
    Country('MO', 'Macao', 'Macanese', state: false),
    Country('MP', 'Northern Mariana Islands', 'Northern Marianan', state: false),
    Country('MQ', 'Martinique', 'Martiniquais', state: false),
    Country('MR', 'Mauritania', 'Mauritanian'),
    Country('MS', 'Montserrat', 'Montserratian', state: false),
    Country('MT', 'Malta', 'Maltese'),
    Country('MU', 'Mauritius', 'Mauritian'),
    Country('MV', 'Maldives', 'Maldivian'),
    Country('MW', 'Malawi', 'Malawian'),
    Country('MX', 'Mexico', 'Mexican'),
    Country('MY', 'Malaysia', 'Malaysian'),
    Country('MZ', 'Mozambique', 'Mozambican'),
    Country('NA', 'Namibia', 'Namibian'),
    Country('NC', 'New Caledonia', 'New Caledonian', state: false),
    Country('NE', 'Niger', 'Nigerien'),
    Country('NF', 'Norfolk Island', 'Norfolk Islander', state: false),
    Country('NG', 'Nigeria', 'Nigerian'),
    Country('NI', 'Nicaragua', 'Nicaraguan'),
    Country('NL', 'Netherlands', 'Dutch'),
    Country('NO', 'Norway', 'Norwegian'),
    Country('NP', 'Nepal', 'Nepali'),
    Country('NR', 'Nauru', 'Nauruan'),
    Country('NU', 'Niue', 'Niuean', state: false),
    Country('NZ', 'New Zealand', 'New Zealander'),
    Country('OM', 'Oman', 'Omani'),
    Country('PA', 'Panama', 'Panamanian'),
    Country('PE', 'Peru', 'Peruvian'),
    Country('PF', 'French Polynesia', 'French Polynesian', state: false),
    Country('PG', 'Papua New Guinea', 'Papua New Guinean'),
    Country('PH', 'Philippines', 'Filipino'),
    Country('PK', 'Pakistan', 'Pakistani'),
    Country('PL', 'Poland', 'Polish'),
    Country('PM', 'Saint Pierre and Miquelon', 'Saint-Pierrais or Miquelonnais', state: false),
    Country('PR', 'Puerto Rico', 'Puerto Rican', state: false),
    Country('PS', 'Palestine', 'Palestinian'),
    Country('PT', 'Portugal', 'Portuguese'),
    Country('PW', 'Palau', 'Palauan'),
    Country('PY', 'Paraguay', 'Paraguayan'),
    Country('QA', 'Qatar', 'Qatari'),
    Country('RE', 'Réunion', 'Réunionese', state: false),
    Country('RO', 'Romania', 'Romanian'),
    Country('RS', 'Serbia', 'Serbian'),
    Country('RU', 'Russia', 'Russian'),
    Country('RW', 'Rwanda', 'Rwandan'),
    Country('SA', 'Saudi Arabia', 'Saudi'),
    Country('SB', 'Solomon Islands', 'Solomon Islander'),
    Country('SC', 'Seychelles', 'Seychellois'),
    Country('SD', 'Sudan', 'Sudanese'),
    Country('SE', 'Sweden', 'Swedish'),
    Country('SG', 'Singapore', 'Singaporean'),
    Country('SH', 'Saint Helena', 'Saint Helenian', state: false),
    Country('SI', 'Slovenia', 'Slovenian'),
    Country('SJ', 'Svalbard and Jan Mayen', 'Norwegian (Svalbard)', state: false),
    Country('SK', 'Slovakia', 'Slovak'),
    Country('SL', 'Sierra Leone', 'Sierra Leonean'),
    Country('SM', 'San Marino', 'Sammarinese'),
    Country('SN', 'Senegal', 'Senegalese'),
    Country('SO', 'Somalia', 'Somali'),
    Country('SR', 'Suriname', 'Surinamese'),
    Country('SS', 'South Sudan', 'South Sudanese'),
    Country('ST', 'São Tomé and Príncipe', 'São Toméan'),
    Country('SV', 'El Salvador', 'Salvadoran'),
    Country('SX', 'Sint Maarten (Dutch part)', 'Sint Maartener', state: false),
    Country('SY', 'Syria', 'Syrian'),
    Country('SZ', 'Eswatini', 'Swazi'),
    Country('TA', 'Tristan da Cunha', 'Saint Helenian', state: false),
    Country('TC', 'Turks and Caicos Islands', 'Turks and Caicos Islander', state: false),
    Country('TD', 'Chad', 'Chadian'),
    Country('TG', 'Togo', 'Togolese'),
    Country('TH', 'Thailand', 'Thai'),
    Country('TJ', 'Tajikistan', 'Tajik'),
    Country('TK', 'Tokelau', 'Tokelauan', state: false),
    Country('TL', 'Timor-Leste', 'Timorese'),
    Country('TM', 'Turkmenistan', 'Turkmen'),
    Country('TN', 'Tunisia', 'Tunisian'),
    Country('TO', 'Tonga', 'Tongan'),
    Country('TR', 'Türkiye', 'Turkish'),
    Country('TT', 'Trinidad and Tobago', 'Trinidadian or Tobagonian'),
    Country('TV', 'Tuvalu', 'Tuvaluan'),
    Country('TW', 'Taiwan', 'Taiwanese'),
    Country('TZ', 'Tanzania', 'Tanzanian'),
    Country('UA', 'Ukraine', 'Ukrainian'),
    Country('UG', 'Uganda', 'Ugandan'),
    Country('US', 'United States', 'American'),
    Country('UY', 'Uruguay', 'Uruguayan'),
    Country('UZ', 'Uzbekistan', 'Uzbek'),
    Country('VA', 'Vatican City', 'Vatican'),
    Country('VC', 'Saint Vincent and the Grenadines', 'Vincentian'),
    Country('VE', 'Venezuela', 'Venezuelan'),
    Country('VG', 'British Virgin Islands', 'British Virgin Islander', state: false),
    Country('VI', 'U.S. Virgin Islands', 'U.S. Virgin Islander', state: false),
    Country('VN', 'Vietnam', 'Vietnamese'),
    Country('VU', 'Vanuatu', 'Ni-Vanuatu'),
    Country('WF', 'Wallis and Futuna', 'Wallisian or Futunan', state: false),
    Country('WS', 'Samoa', 'Samoan'),
    Country('XK', 'Kosovo', 'Kosovar'),
    Country('YE', 'Yemen', 'Yemeni'),
    Country('YT', 'Mayotte', 'Mahoran', state: false),
    Country('ZA', 'South Africa', 'South African'),
    Country('ZM', 'Zambia', 'Zambian'),
    Country('ZW', 'Zimbabwe', 'Zimbabwean'),
  ];
}
