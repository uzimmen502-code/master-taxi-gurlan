// Тезлик аудити 2026-12-14 P0 «Илова очилиши» (эга 2026-12-15): тил файли (~650 КБ) фон isolate'да декод
// қилинади, натижа тил бўйича БИТТА (MaterialApp қайта қурилганда / OfflineL10n да қайта декод йўқ), `main()`
// олдиндан юклайди — уй биринчи кадрданоқ тўғри тилда.
//   flutter test test/l10n/app_localizations_cache_test.dart
import 'dart:convert';
import 'dart:io';

import 'package:ava_gurlan/core/l10n/offline_l10n.dart';
import 'package:ava_gurlan/l10n/app_localizations.dart';
import 'package:ava_gurlan/utils/locale_utils.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

Map<String, String> _fromFile(String code) =>
    (json.decode(File('assets/lang/$code.json').readAsStringSync()) as Map<String, dynamic>)
        .map((k, v) => MapEntry(k, v.toString()));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  var isolateDecodes = 0;
  setUp(() {
    AppLocalizations.resetCacheForTest();
    isolateDecodes = 0;
    // Ҳақиқий фон isolate (compute) — фақат ҳисоблагич қўшилган.
    AppLocalizations.decoder = (bytes) {
      isolateDecodes++;
      return compute(decodeLangJson, bytes);
    };
    SharedPreferences.setMockInitialValues({'saved_language': 'uz', 'saved_script': 'Cyrl'});
    OfflineL10n.invalidate();
  });
  tearDown(AppLocalizations.resetCacheForTest);

  test('decodeLangJson — файлнинг ўзи (3 тил, ҳар калит ва матн бир хил)', () {
    for (final code in ['uz_Cyrl', 'uz_Latn', 'ru']) {
      final bytes = Uint8List.fromList(File('assets/lang/$code.json').readAsBytesSync());
      expect(decodeLangJson(bytes), _fromFile(code), reason: code);
    }
  });

  test('фон isolate орқали юкланади, натижа файл билан бир хил; иккинчиси — кешдан, синхрон', () async {
    final m = await AppLocalizations.strings('uz_Cyrl');
    expect(m, _fromFile('uz_Cyrl'));
    expect(isolateDecodes, 1);
    final again = AppLocalizations.strings('uz_Cyrl');
    expect(again, isA<SynchronousFuture<Map<String, String>?>>());
    expect(identical(await again, m), isTrue);
    expect(isolateDecodes, 1, reason: 'қайта декод йўқ');
  });

  test('бир вақтдаги чақирувлар (main() олдиндан юклаш + Localizations) — битта декод', () async {
    AppLocalizations.preload(LocaleUtils.ru);
    final a = AppLocalizations.strings('ru');
    final b = AppLocalizations.strings('ru');
    expect(identical(await a, await b), isTrue);
    expect(isolateDecodes, 1);
  });

  test('delegate: shouldReload — false; кешда бўлса load синхрон (бўш ойна йўқ)', () async {
    const delegate = AppLocalizations.delegate;
    expect(delegate.shouldReload(delegate), isFalse);
    await AppLocalizations.strings('uz_Latn');
    final f = delegate.load(LocaleUtils.uzLatn);
    expect(f, isA<SynchronousFuture<AppLocalizations>>());
    expect((await f).translate('sm_title'), _fromFile('uz_Latn')['sm_title']);
    expect(isolateDecodes, 1);
  });

  test('файл ўқилмаса — default матнлар, кешга ёзилмайди (кейин яна уринилади)', () async {
    expect(await AppLocalizations.strings('nope'), isNull);
    expect(AppLocalizations.cachedStrings('nope'), isNull);
    final decode = AppLocalizations.decoder;
    AppLocalizations.decoder = (_) async => throw StateError('bad file');
    final l = AppLocalizations(LocaleUtils.uzCyrl);
    await l.load();
    expect(l.translate('ok'), 'OK', reason: 'default (лотин) матн');
    expect(AppLocalizations.cachedStrings('uz_Cyrl'), isNull);
    AppLocalizations.decoder = decode;
    await l.load();
    expect(l.translate('ok'), _fromFile('uz_Cyrl')['ok']);
  });

  test('OfflineL10n — ўша карта (файл иккинчи марта декод қилинмайди)', () async {
    await AppLocalizations.strings('uz_Cyrl');
    expect(await OfflineL10n.tr('sm_title'), _fromFile('uz_Cyrl')['sm_title']);
    expect(isolateDecodes, 1);
  });

  testWidgets('main() олдиндан юкласа — MaterialApp биринчи кадрданоқ тўғри тилда', (t) async {
    await t.runAsync(() async {
      AppLocalizations.preload(LocaleUtils.uzCyrl);
      await AppLocalizations.strings('uz_Cyrl');
    });
    await t.pumpWidget(MaterialApp(
      locale: LocaleUtils.uzCyrl,
      supportedLocales: LocaleUtils.supportedAppLocales,
      localizationsDelegates: const [
        AppLocalizations.delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      home: Builder(builder: (context) => Text(AppLocalizations.tr(context, 'sm_title'))),
    ));
    // Битта pumpWidget — қўшимча кутишсиз.
    expect(find.text(_fromFile('uz_Cyrl')['sm_title']!), findsOneWidget);
    expect(isolateDecodes, 1);
    await t.pumpWidget(const SizedBox());
  });
}
