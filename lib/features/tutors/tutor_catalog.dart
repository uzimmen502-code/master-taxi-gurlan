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
