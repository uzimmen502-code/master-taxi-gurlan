// Кабинет → «Компьютерда кириш» қатори (эга 2026-12-26): «бу тугма профилдаги бошқа тугмалар билан
// бир вақтда очилсин».
//
// Symptom: қатор Кабинет очилгандан анча кейин пайдо бўларди.
// Root cause: қатор сервер жавобигача яширин эди (`_webSessionsVisible = false`) — қурилма изи
// йиғилиб, `qrWebSessionsList` жавоб бергандагина кўрсатиларди; тармоқ хатосида умуман чиқмасди.
// Fix: жавоб кутилмайди — қатор дарҳол чиқади; фақат сервер аниқ «ёпиқ» деса ва фаол web кириш
// бўлмаса яширилади ([webSessionsRowVisible]).
import 'dart:io';

import 'package:ava_gurlan/features/qr_login/data/qr_login_api.dart';
import 'package:flutter_test/flutter_test.dart';

QrWebSessionsList _list({required bool enabled, int items = 0}) => QrWebSessionsList(
      enabled: enabled,
      canManage: false,
      items: [for (var i = 0; i < items; i++) QrWebSessionItem(webSessionId: 'ws$i', browserLabel: 'Chrome')],
    );

void main() {
  group('«Компьютерда кириш» қатори — кўриниш қоидаси', () {
    test('ижобий: сервер жавоби ҲАЛИ ЙЎҚ — қатор кўринади (бошқа қаторлар билан бирга)', () {
      expect(webSessionsRowVisible(null), isTrue);
    });

    test('ижобий: сервер «очиқ» деди — кўринади (уланган компьютер бўлмаса ҳам)', () {
      expect(webSessionsRowVisible(_list(enabled: true)), isTrue);
      expect(webSessionsRowVisible(_list(enabled: true, items: 2)), isTrue);
    });

    test('салбий: сервер «ёпиқ» деди ва фаол web кириш йўқ — яширилади', () {
      expect(webSessionsRowVisible(_list(enabled: false)), isFalse);
    });

    test('чегара: «ёпиқ», лекин фаол web кириш бор — кўринади (чиқиш мумкин бўлсин, эга 2026-11-28)', () {
      expect(webSessionsRowVisible(_list(enabled: false, items: 1)), isTrue);
    });
  });

  group('Кабинет экрани шу қоидани ишлатади (жавобни кутмайди)', () {
    final src = File('lib/features/profile/screens/profile_screen.dart').readAsStringSync();

    test('қатор кўриниши — фақат телефонда, [webSessionsRowVisible] орқали', () {
      expect(src, contains('bool get _webSessionsVisible => !kIsWeb && webSessionsRowVisible(_webList);'));
      expect(src, contains('if (_webSessionsVisible)'));
    });

    test('бошланғич ҳолат «яширин» эмас: эски `_webSessionsVisible = false/true` белгилари йўқ', () {
      expect(src, isNot(contains('_webSessionsVisible = false')));
      expect(src, isNot(contains('_webSessionsVisible = true')));
    });

    test('жараёнда бир марта сўралади: кеш бўлса сервер қайта чақирилмайди (§37)', () {
      expect(src, contains('QrWebSessionsList? _webList = FirebaseQrLoginApi.cachedList;'));
      expect(src, contains('if (_webList != null) return;'));
    });

    test('веб нусхада сервер умуман сўралмайди', () {
      expect(src, contains('if (!kIsWeb) unawaited(_probeWebSessions());'));
    });
  });
}
