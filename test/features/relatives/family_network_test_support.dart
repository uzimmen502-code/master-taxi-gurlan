// «Қариндошларим» (S2) виджет тестлари учун ёрдамчи: сохта [FamilyApi] (чақирувлар ёзилади), ҳақиқий uz_Cyrl
// матнлари (`assets/lang/uz_Cyrl.json`, калит унутилса — хом калит чиқади ва тест йиқилади), тайёр оила кўриниши.

import 'package:ava_gurlan/features/relatives/data/family_api.dart';
import 'package:ava_gurlan/features/relatives/data/family_view_store.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../restaurants/restaurants_l10n_harness.dart';

final cyr = JsonL10nDelegate('uz_Cyrl');

/// uz_Cyrl (`Locale('uz')` — ёзув коди йўқ → `contentLang == 'uz_Cyrl'`).
MaterialApp famApp(Widget home, {double textScale = 1}) => MaterialApp(
      locale: const Locale('uz'),
      supportedLocales: const [Locale('uz')],
      localizationsDelegates: [
        cyr,
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(textScale)),
        child: child!,
      ),
      home: home,
    );

String tr(String key) => cyr.tr(key);

FirebaseFunctionsException treeErr(String code, {String uz = '', Map<String, Object?> extra = const {}}) =>
    FirebaseFunctionsException(
      code: 'failed-precondition',
      message: code,
      details: {
        'code': code,
        if (uz.isNotEmpty) 'messages': {'uz_Cyrl': uz, 'uz_Latn': 'lat', 'ru': 'ru'},
        ...extra,
      },
    );

class FakeFamilyApi implements FamilyApi {
  FakeFamilyApi({Map<String, dynamic>? view}) : view = view ?? sampleView();

  Map<String, dynamic> view;
  List<Map<String, dynamic>> generationsRows = const [];
  final calls = <(String, Map<String, dynamic>)>[];

  /// Амал номи → навбатдаги хато(лар) (биринчиси олинади).
  final errors = <String, List<Object>>{};
  Map<String, dynamic> invite = const {};
  bool phoneVerified = true;
  Map<String, dynamic> addResult = const {'ok': true, 'nodeId': 'new1'};
  Map<String, dynamic> sendResult = const {'ok': true, 'inviteId': 'inv1'};

  Future<Map<String, dynamic>> _do(String name, Map<String, dynamic> args, Map<String, dynamic> result) async {
    calls.add((name, args));
    final q = errors[name];
    if (q != null && q.isNotEmpty) throw q.removeAt(0);
    return result;
  }

  List<Map<String, dynamic>> callsOf(String name) => [for (final c in calls) if (c.$1 == name) c.$2];

  @override
  Future<Map<String, dynamic>> getFamilyView({String? knownFp, String? generationsRootId}) => _do(
        'getFamilyView',
        {'knownFp': knownFp, 'generationsRootId': generationsRootId},
        {...view, if (generationsRootId != null) 'generations': generationsRows},
      );

  @override
  Future<Map<String, dynamic>> addTreeRelative(Map<String, dynamic> args) => _do('addTreeRelative', args, addResult);

  @override
  Future<Map<String, dynamic>> updateTreePerson(Map<String, dynamic> args) =>
      _do('updateTreePerson', args, {'ok': true, 'nodeId': args['nodeId'], 'changed': <String>[]});

  @override
  Future<Map<String, dynamic>> setTreeMarriage(Map<String, dynamic> args) => _do('setTreeMarriage', args, {'ok': true});

  @override
  Future<Map<String, dynamic>> setTreePersonDeceased(Map<String, dynamic> args) =>
      _do('setTreePersonDeceased', args, {'ok': true, 'nodeId': args['nodeId'], 'cancelledInvites': 0});

  @override
  Future<Map<String, dynamic>> sendTreeLinkInvite(Map<String, dynamic> args) => _do('sendTreeLinkInvite', args, sendResult);

  @override
  Future<Map<String, dynamic>> getTreeInvite({String? token, String? inviteId}) =>
      _do('getTreeInvite', {'token': token, 'inviteId': inviteId}, invite);

  @override
  Future<Map<String, dynamic>> respondTreeLinkInvite({String? token, String? inviteId, required bool accept}) =>
      _do('respondTreeLinkInvite', {'token': token, 'inviteId': inviteId, 'accept': accept},
          {'ok': true, 'status': accept ? 'accepted' : 'declined'});

  @override
  Future<Map<String, dynamic>> undoTreeOperation(String historyId) =>
      _do('undoTreeOperation', {'historyId': historyId}, {'ok': true});

  @override
  Future<Map<String, dynamic>> getMyPhoneVerification() =>
      _do('getMyPhoneVerification', const {}, {'verified': phoneVerified, 'gateActive': true});

  @override
  Future<Map<String, dynamic>> ensureMyTree() => _do('ensureMyTree', const {}, {'ok': true, 'migrated': 0});

  @override
  Future<String> openFamilyChat(String nodeId) async =>
      '${(await _do('openFamilyChat', {'nodeId': nodeId}, {'ok': true, 'chatId': 'fm-chat1'}))['chatId']}';
}

Map<String, dynamic> row(String id, String code, String side, String group,
        {String name = '',
        String gender = '',
        bool deceased = false,
        int? deathYear,
        int? birthYear,
        bool claimed = false,
        bool placeholder = false,
        bool self = false,
        String half = '',
        List<String> alt = const [],
        String fatherId = '',
        String motherId = '',
        String spouseId = '',
        int updatedAtMs = 1000}) =>
    {
      'id': id,
      'code': code,
      'side': side,
      'group': group,
      'degree': 1,
      'name': name,
      'gender': gender,
      'isDeceased': deceased,
      if (deathYear != null) 'deathYear': deathYear,
      if (birthYear != null) 'birthYear': birthYear,
      'claimed': claimed,
      'isPlaceholder': placeholder,
      'hidden': placeholder,
      'isSelf': self,
      if (half.isNotEmpty) 'half': half,
      if (alt.isNotEmpty) 'alt': alt,
      if (fatherId.isNotEmpty) 'fatherId': fatherId,
      if (motherId.isNotEmpty) 'motherId': motherId,
      if (spouseId.isNotEmpty) 'spouseId': spouseId,
      if (spouseId.isNotEmpty) 'pairIds': [spouseId],
      'updatedAtMs': updatedAtMs,
    };

/// Мен (эркак) + ота (вафот этган) + она (AVA'да) + хотин + ука (ота бир) + ўғил + амаки + placeholder.
/// Боғланишлар (сервер `linksOf`): отанинг отаси — placeholder `gp` (амаки билан умумий), отанинг онаси йўқ.
Map<String, dynamic> sampleView() => {
      'ok': true,
      'fp': 'fp1',
      'componentId': 'c1',
      'selfId': 'me',
      'rows': [
        row('me', 'self', 'close', 'self', name: 'Алишер Каримов', gender: 'male', self: true,
            fatherId: 'f', motherId: 'm', spouseId: 'w'),
        row('f', 'father', 'close', 'parents', name: 'Карим Каримов', gender: 'male', deceased: true, birthYear: 1950,
            deathYear: 2019, fatherId: 'gp', spouseId: 'm'),
        row('m', 'mother', 'close', 'parents', name: 'Гулнора Каримова', gender: 'female', claimed: true, spouseId: 'f'),
        row('w', 'wife', 'close', 'spouse', name: 'Дилноза', gender: 'female', spouseId: 'me'),
        row('b', 'younger_brother', 'close', 'brothers', name: 'Бобур', gender: 'male', half: 'paternal', fatherId: 'f'),
        row('s', 'son', 'close', 'children', name: 'Жасур', gender: 'male', fatherId: 'me', motherId: 'w'),
        row('u', 'paternal_uncle', 'father', 'amaki', name: 'Рустам', gender: 'male', fatherId: 'gp'),
        row('ph', 'paternal_aunt', 'father', 'amma', placeholder: true),
        row('gp', 'grandfather', 'father', 'grandparents', gender: 'male', placeholder: true),
      ],
    };

Future<FamilyViewStore> readyStore(FakeFamilyApi api, {String uid = '998901234567'}) async {
  SharedPreferences.setMockInitialValues({});
  final store = FamilyViewStore(uid: uid, api: api);
  await store.refresh();
  return store;
}
