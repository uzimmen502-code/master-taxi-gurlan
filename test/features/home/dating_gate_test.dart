import 'package:ava_gurlan/features/home/widgets/home_dating_section.dart';
import 'package:flutter_test/flutter_test.dart';

String _birthDateForAge(int age) {
  final now = DateTime.now();
  // Tug'ilgan kunni o'tgan qilib olamiz — yosh aniq `age` bo'lsin.
  final d = DateTime(now.year - age, 1, 1);
  return '${d.year}-01-01';
}

void main() {
  group('datingSectionVisibleFor — 18+ darvozasi', () {
    test('18 yosh — ko‘rinadi', () {
      expect(datingSectionVisibleFor(_birthDateForAge(18)), isTrue);
    });

    test('25 yosh — ko‘rinadi', () {
      expect(datingSectionVisibleFor(_birthDateForAge(25)), isTrue);
    });

    // Ega 2026-11-29: «18 dan 50 gaça özgartir» (ikkala çet kiradi; avval 18..60, undan oldin 18..45).
    test('50 yosh — ko‘rinadi, 51 yosh — KO‘RINMAYDI', () {
      expect(kDatingMinViewerAge, 18);
      expect(kDatingMaxViewerAge, 50);
      expect(datingSectionVisibleFor(_birthDateForAge(45)), isTrue);
      expect(datingSectionVisibleFor(_birthDateForAge(46)), isTrue);
      expect(datingSectionVisibleFor(_birthDateForAge(50)), isTrue);
      expect(datingSectionVisibleFor(_birthDateForAge(51)), isFalse);
      expect(datingSectionVisibleFor(_birthDateForAge(60)), isFalse);
      expect(datingSectionVisibleFor(_birthDateForAge(70)), isFalse);
    });

    test('17 yosh — KO‘RINMAYDI', () {
      expect(datingSectionVisibleFor(_birthDateForAge(17)), isFalse);
    });

    test('bo‘sh tug‘ilgan sana — KO‘RINMAYDI', () {
      // Ega qarori: yoshi noma'lum foydalanuvchiga 18+ bo'lim
      // ko'rsatilmaydi.
      expect(datingSectionVisibleFor(''), isFalse);
      expect(datingSectionVisibleFor('   '), isFalse);
    });

    test('buzuq sana — KO‘RINMAYDI', () {
      expect(datingSectionVisibleFor('nomalum'), isFalse);
      expect(datingSectionVisibleFor('2026-13-45'), isFalse);
    });

    test('nuqtali format ham tushuniladi', () {
      final now = DateTime.now();
      expect(datingSectionVisibleFor('01.01.${now.year - 30}'), isTrue);
      expect(datingSectionVisibleFor('01.01.${now.year - 10}'), isFalse);
    });
  });

  // Ega 2026-11-29: sana yöq — yaşirilmaydi, izoh; yoş taşqarida — hech narsa.
  group('datingViewerAccess / datingGridTileVisible', () {
    test('bo‘sh / null sana — needsBirthDate, grid plitkasi ko‘rinadi', () {
      expect(datingViewerAccess(null), DatingViewerAccess.needsBirthDate);
      expect(datingViewerAccess(''), DatingViewerAccess.needsBirthDate);
      expect(datingViewerAccess('  '), DatingViewerAccess.needsBirthDate);
      expect(datingGridTileVisible(null), isTrue);
      expect(datingGridTileVisible(''), isTrue);
    });
    test('18..50 — allowed (chegaralar kiradi)', () {
      for (final a in [18, 30, 50]) {
        expect(datingViewerAccess(_birthDateForAge(a)), DatingViewerAccess.allowed, reason: '$a');
        expect(datingGridTileVisible(_birthDateForAge(a)), isTrue, reason: '$a');
      }
    });
    test('17 / 51 / buzuq sana — hidden, plitka yo‘q (izoh ham yo‘q)', () {
      for (final b in [_birthDateForAge(17), _birthDateForAge(51), 'nomalum']) {
        expect(datingViewerAccess(b), DatingViewerAccess.hidden, reason: b);
        expect(datingGridTileVisible(b), isFalse, reason: b);
      }
    });
  });

  group('datingInitial — rasm o‘rniga bosh harf', () {
    test('kirill ism', () {
      expect(datingInitial('Азиза'), 'А');
    });

    test('lotin ism', () {
      expect(datingInitial('aziza'), 'A');
    });

    test('bo‘shliq bilan boshlansa trim qilinadi', () {
      expect(datingInitial('  Дилноза'), 'Д');
    });

    test('bo‘sh ism — savol belgisi', () {
      expect(datingInitial(''), '?');
      expect(datingInitial('   '), '?');
    });

    test('emoji bilan boshlansa yiqilmaydi', () {
      expect(datingInitial('🌸Гул'), '🌸');
    });
  });
}
