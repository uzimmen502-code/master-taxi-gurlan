// Эга 2026-11-30: «Бош экрандаги энг тепадаги каруселли банерни пастдаги банерларга тенглаштириб бўладими, барчасини
// битта экранда таҳрирлаш, созлаш учун?» — тепа банер, карусел банерлар ва админ матнлари битта «Бош экран рекламаси»
// бўлимида; тепа банер тарифи алоҳида («шуниси»).
// splash_ads_admin_screen.dart `dart:html` (web_image_compress) импорт қилади — VM тестида юкланмайди; виджет
// қисми веб қурилмада кўз билан текширилади, бу ерда — манба.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  group('admin_shell.dart манбаси', () {
    final src = File('lib/features/admin_web/screens/admin_shell.dart').readAsStringSync();
    test('битта «Бош экран рекламаси» бўлими; аввалги учта бўлим йўқ', () {
      expect("label: 'Бош экран рекламаси'".allMatches(src).length, 1);
      expect(src.contains('return const HomeAdsAdminScreen();'), isTrue);
      for (final old in ['Тепа банер рекламаси', 'Бош экран банер рекламаси', 'Бегущая строка', 'Splash реклама']) {
        expect(src.contains("label: '$old'"), isFalse, reason: old);
        expect(src.contains("section.label == '$old'"), isFalse, reason: old);
      }
    });
    test('учала варақ: тепа банер (home_top_ticker), карусел банерлар (home_banner), админ матнлари', () {
      final s = File('lib/features/admin_web/screens/home_ads_admin_screen.dart').readAsStringSync();
      expect(s.contains("SplashAdsAdminScreen(placement: 'home_top_ticker', embedded: true)"), isTrue);
      expect(s.contains("SplashAdsAdminScreen(placement: 'home_banner', embedded: true)"), isTrue);
      expect(s.contains('AdminHomeTickerScreen()'), isTrue);
      // 2-тур: «Илова юкланишдаги ҳам шу бўлим ичига»; «Карусел банер номи - Пастдаги банерлар бўлсин».
      expect(s.contains('SplashAdsAdminScreen(embedded: true)'), isTrue);
      expect(s.contains("text: 'Илова юкланишида'"), isTrue);
      expect(s.contains("text: 'Пастдаги банерлар'"), isTrue);
      expect(s.contains('Карусел банерлар'), isFalse);
    });
  });

  test('ичма-ич режим: сарлавҳасиз, Модерация / Тариф варақлари; тепа банер тариф матни янгиланди', () {
    final s = File('lib/features/admin_web/screens/splash_ads_admin_screen.dart').readAsStringSync();
    expect(s.contains('if (embedded) {'), isTrue);
    expect(s.contains('ҳар слайд 4 сония'), isTrue);
    expect(s.contains("svc.isTicker && '\${cr['imageUrl'] ?? ''}'.isNotEmpty"), isTrue, reason: 'расмли тепа банер — банер картаси');
  });
}
