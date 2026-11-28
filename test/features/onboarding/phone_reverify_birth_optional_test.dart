import 'dart:convert';
import 'dart:io';

import 'package:ava_gurlan/features/onboarding/screens/phone_reverify_screen.dart';
import 'package:flutter_test/flutter_test.dart';

/// Эга 2026-11-29: туғилган сана рўйхатдан ўтишда ва қайта киришда ИХТИЁРИЙ.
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

  group('матнлар (3 тил): майдон ихтиёрий, «мажбурий» хатоси йўқ', () {
    Map<String, dynamic> lang(String code) =>
        jsonDecode(File('assets/lang/$code.json').readAsStringSync()) as Map<String, dynamic>;

    test('ob_birth_enter — ихтиёрий деб ёзилган', () {
      expect(lang('uz_Cyrl')['ob_birth_enter'], 'Туғилган кун (ихтиёрий)');
      expect(lang('uz_Latn')['ob_birth_enter'], 'Tuğilgan kun (ixtiyoriy)');
      expect(lang('ru')['ob_birth_enter'], 'Дата рождения (необязательно)');
    });
    test('ob_err_birth_required калити олиб ташланган', () {
      for (final code in ['uz_Cyrl', 'uz_Latn', 'ru']) {
        expect(lang(code).containsKey('ob_err_birth_required'), isFalse, reason: code);
      }
    });
  });
}
