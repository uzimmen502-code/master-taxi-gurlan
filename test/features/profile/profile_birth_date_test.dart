// Эга 2026-12-17 (якуний «(б)»): туғилган сана фақат ЯНГИ рўйхатдан ўтишда мажбурий; эски фойдаланувчига тўсувчи
// «ёш ва жинс» ойнаси ЙЎҚ (мавжуд эслатмалар — бош саҳифа карточкаси ва ҳафталик пуш — қолади).
import 'dart:convert';
import 'dart:io';

import 'package:ava_gurlan/features/onboarding/widgets/birth_date_input_formatter.dart';
import 'package:ava_gurlan/features/profile/controllers/profile_controller.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('профил: календардан келган КК.ОО.ЙЙЙЙ сана қабул қилинади (bug 2026-12-17)', () {
    final now = DateTime(2026, 12, 17);
    test('КК.ОО.ЙЙЙЙ ва эски ЙЙЙЙ-ОО-КК — ўтади', () {
      expect(ProfileController.isValidProfileBirthDate('15.03.1971', now: now), isTrue);
      expect(ProfileController.isValidProfileBirthDate('1971-03-15', now: now), isTrue);
    });
    test('чегара: бугун ва 01.01.1920 — ўтади', () {
      expect(ProfileController.isValidProfileBirthDate('17.12.2026', now: now), isTrue);
      expect(ProfileController.isValidProfileBirthDate('01.01.1920', now: now), isTrue);
    });
    test('келажак, 1920 дан олдин, нотўғри кун, бўш — ўтмайди', () {
      expect(ProfileController.isValidProfileBirthDate('18.12.2026', now: now), isFalse);
      expect(ProfileController.isValidProfileBirthDate('31.12.1919', now: now), isFalse);
      expect(ProfileController.isValidProfileBirthDate('31.02.2000', now: now), isFalse);
      expect(ProfileController.isValidProfileBirthDate('', now: now), isFalse);
    });
  });

  group('BirthDateInputFormatter (умумий)', () {
    TextEditingValue fmt(String s) =>
        BirthDateInputFormatter().formatEditUpdate(TextEditingValue.empty, TextEditingValue(text: s));
    test('рақамлар — КК.ОО.ЙЙЙЙ, нуқталар ўзи қўйилади', () {
      expect(fmt('15051995').text, '15.05.1995');
      expect(fmt('1505').text, '15.05');
      expect(fmt('1').text, '1');
    });
    test('рақам бўлмаган белгилар ташланади, 8 рақамдан ортиғи кесилади', () {
      expect(fmt('15/05/1995').text, '15.05.1995');
      expect(fmt('150519951234').text, '15.05.1995');
    });
  });

  group('эски фойдаланувчи тўсилмайди: «ёш ва жинс» ойнаси олиб ташланган', () {
    test('бош саҳифада мажбурий ойна чақирилмайди', () {
      final src = File('lib/features/home/home_screen.dart').readAsStringSync();
      expect(src.contains('profile_required_sheet'), isFalse);
      expect(src.contains('showProfileRequiredSheet'), isFalse);
      expect(File('lib/features/profile/widgets/profile_required_sheet.dart').existsSync(), isFalse);
    });
    test('pgate_* калитлари 3 тилда йўқ, ob_err_birth_required бор', () {
      for (final code in ['uz_Cyrl', 'uz_Latn', 'ru']) {
        final m = jsonDecode(File('assets/lang/$code.json').readAsStringSync()) as Map<String, dynamic>;
        expect(m.keys.where((k) => k.startsWith('pgate_')), isEmpty, reason: code);
        expect((m['ob_err_birth_required'] as String?)?.trim().isNotEmpty, isTrue, reason: code);
      }
    });
    test('мавжуд эслатма (бош саҳифа «Туғилган кунингизни киритинг» карточкаси) жойида', () {
      final src = File('lib/features/home/home_screen.dart').readAsStringSync();
      expect(src.contains('birthDatePromptVisibleFor'), isTrue);
    });
  });
}
