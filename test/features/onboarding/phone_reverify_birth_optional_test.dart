import 'dart:convert';
import 'dart:io';

import 'package:ava_gurlan/features/onboarding/screens/phone_reverify_screen.dart';
import 'package:flutter_test/flutter_test.dart';

/// Қайта кириш: «Профил» қадами туғилган санага боғлиқ эмас (эски фойдаланувчи тўсилмайди — бош саҳифа карточкаси
/// ва ҳафталик пуш эслатади). Эга 2026-12-17 (якуний «(б)»): туғилган сана фақат ЯНГИ рўйхатдан ўтишда МАЖБУРИЙ.
void main() {
  group('қайта кириш: «Профил» қадами туғилган санага боғлиқ эмас', () {
    test('манзил бор — қадам кўрсатилади (сана бўлмаса ҳам)', () {
      expect(reverifyShowsProfileStep(address: 'Гурлан, Навоий кўчаси 5'), isTrue);
    });
    test('манзил бўш ёки бўшлиқ — қадам йўқ, тўғри Бош саҳифага', () {
      expect(reverifyShowsProfileStep(address: ''), isFalse);
      expect(reverifyShowsProfileStep(address: '   '), isFalse);
    });
  });

  group('матнлар (3 тил): майдон мажбурий, «мажбурий» хатоси бор', () {
    Map<String, dynamic> lang(String code) =>
        jsonDecode(File('assets/lang/$code.json').readAsStringSync()) as Map<String, dynamic>;

    test('ob_birth_enter — мажбурий деб ёзилган', () {
      expect(lang('uz_Cyrl')['ob_birth_enter'], 'Туғилган кун (мажбурий)');
      expect(lang('uz_Latn')['ob_birth_enter'], 'Tuğilgan kun (majburiy)');
      expect(lang('ru')['ob_birth_enter'], 'Дата рождения (обязательно)');
    });
    test('ob_err_birth_required калити учала тилда бор', () {
      for (final code in ['uz_Cyrl', 'uz_Latn', 'ru']) {
        expect((lang(code)['ob_err_birth_required'] as String?)?.trim().isNotEmpty, isTrue, reason: code);
      }
    });
  });
}
