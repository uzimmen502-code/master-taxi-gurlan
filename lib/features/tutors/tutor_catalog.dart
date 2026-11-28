import 'package:flutter/material.dart';

/// «Ўқув марказлари ва репетиторлар» (эга 2026-11-28) — рўйхатлар.
///
/// ЯГОНА манба — сервер `functions/tutors.js` (`SUBJECTS`, `TITLES`, `SCOPES`, `MODES`, `PRICE_KEYS`): сервер
/// текширади, илова шу ID'ларни кўрсатади (суғурта `kInsuranceVehicleTypes` каби). Номлар — `assets/lang`
/// (`tutor_subj_<id>`, `tutor_title_<id>` …). Админ фанлар рўйхатини таҳрирлай олмайди (эга).

/// Модуль ID (`kKnownModuleIds`, админ «Ҳудудлар ва хизматлар»).
const kTutorsModuleId = 'tutors';

/// Фанлар — сервер тартибида (эга рўйхати + «Абитуриентларни тайёрлаш»).
const kTutorSubjects = <String>[
  'math', 'english', 'russian', 'native_lit', 'physics', 'chemistry',
  'biology', 'history', 'geography', 'informatics', 'abiturient',
];

/// Илмий унвон/даража/тоифа — тайёр рўйхат (энг кўпи [kTutorMaxTitles]).
const kTutorTitles = <String>[
  'higher_category', 'first_category', 'second_category', 'master', 'phd', 'dsc', 'docent', 'professor', 'intl_cert',
];
const kTutorMaxTitles = 3;

/// Фан бўйича сертификат/даража (сервер `CERTS`, эга 2026-11-29): фан → тур → даражалар. Фанга энг кўпи битта;
/// фақат карточкада кўрсатилади (фильтр йўқ).
List<String> _range(double from, double to, double step, String Function(double) fmt) =>
    [for (var v = from; v <= to + 1e-9; v += step) fmt(v)];
const _kNational = ['A+', 'A', 'B+', 'B', 'C+', 'C'];
const _kCefr = ['B1', 'B2', 'C1', 'C2'];
final Map<String, Map<String, List<String>>> kTutorCerts = {
  'english': {
    'ielts': _range(5, 9, 0.5, (v) => v.toStringAsFixed(1)),
    'cefr': _kCefr,
    'toefl': _range(40, 120, 1, (v) => v.round().toString()),
  },
  'russian': {'torfl': const ['1', '2', '3', '4'], 'cefr': _kCefr},
  for (final s in const ['math', 'native_lit', 'history', 'physics', 'chemistry', 'biology', 'geography'])
    s: {'national': _kNational},
};

/// ТРКИ даражаси → CEFR (кўрсатиш учун).
const _kTorflCefr = {'1': 'B1', '2': 'B2', '3': 'C1', '4': 'C2'};

String tutorCertTypeKey(String type) => 'tutor_cert_$type';

/// Карточкадаги даража матни: «IELTS 7.5», «ТРКИ-2 (B2)», «Миллий сертификат A+». [typeLabel] — таржима қилинган тур номи.
String tutorCertLevelText(String type, String level, String typeLabel) => switch (type) {
      'torfl' => '$typeLabel-$level (${_kTorflCefr[level] ?? ''})',
      _ => '$typeLabel $level',
    };

/// Хизмат кўрсатиш кенглиги — ўқитувчи танлайди.
const kTutorScopes = <String>['district', 'region', 'republic'];

/// Дарс шакли.
const kTutorModes = <String>['online', 'offline', 'both'];

/// Бир соатлик (60 дақиқа) дарс нархи катаклари; гуруҳ — бир ўқувчи учун.
const kTutorPriceKeys = <String>['individualOnline', 'individualOffline', 'groupOnline', 'groupOffline'];
/// Эга 2026-11-29: энг ками 10 000 сўм (сервер `MIN_PRICE` билан бир хил).
const kTutorMinPrice = 10000;
const kTutorMaxPrice = 10000000;

const _subjectIcons = <String, IconData>{
  'math': Icons.calculate_rounded,
  'english': Icons.translate_rounded,
  'russian': Icons.translate_rounded,
  'native_lit': Icons.menu_book_rounded,
  'physics': Icons.bolt_rounded,
  'chemistry': Icons.science_rounded,
  'biology': Icons.eco_rounded,
  'history': Icons.account_balance_rounded,
  'geography': Icons.public_rounded,
  'informatics': Icons.computer_rounded,
  'abiturient': Icons.school_rounded,
};

IconData tutorSubjectIcon(String id) => _subjectIcons[id] ?? Icons.school_rounded;

String tutorSubjectKey(String id) => 'tutor_subj_$id';
String tutorTitleKey(String id) => 'tutor_title_$id';
String tutorScopeKey(String id) => 'tutor_scope_$id';
String tutorModeKey(String id) => 'tutor_mode_$id';

bool tutorOffersOnline(String mode) => mode == 'online' || mode == 'both';
bool tutorOffersOffline(String mode) => mode == 'offline' || mode == 'both';
