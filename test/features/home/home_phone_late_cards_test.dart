// Bug 2026-11-30 (эга: «мен рўйхатдан ўтганман лекин Суғурта кўринмаяпти»).
// Symptom: «Машинангизни суғурталанг» карточкаси чиқмайди, insuranceGetMyState ҳеч чақирилмайди.
// Root cause: бош экран очилганда HomeController.phone ҳали бўш (асинхрон юкланади) → carInsuranceStateCached('')
// серверсиз «ёпиқ» қайтаради; рақам кейин юкланса ҳам қайта текширилмас эди (фақат тортиб янгилашда).
// Fix: HomeController тингланади — рақам пайдо бўлганда суғурта ва байрам карточкалари қайта текширилади.
import 'dart:io';

import 'package:ava_gurlan/features/car_insurance/widgets/car_insurance_home_section.dart';
import 'package:ava_gurlan/features/home/home_screen.dart' show homePhoneBecameAvailable;
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('рақам пайдо бўлди / ўзгарди — қайта текшириш; бўш ёки ўша — йўқ', () {
    expect(homePhoneBecameAvailable('', '998901234567'), isTrue);
    expect(homePhoneBecameAvailable('998901234567', '998907654321'), isTrue);
    expect(homePhoneBecameAvailable('998901234567', '998901234567'), isFalse);
    expect(homePhoneBecameAvailable('', ''), isFalse);
    expect(homePhoneBecameAvailable('998901234567', ''), isFalse);
  });

  test('рақам бўш бўлса суғурта ҳолати серверсиз «ёпиқ» (шунинг учун рақам юклангач қайта сўраш шарт)', () async {
    var calls = 0;
    expect(await carInsuranceHomeVisible('', loader: () async { calls++; throw StateError('x'); }), isFalse);
    expect(calls, 0);
  });

  test('home_screen HomeController рақамини тинглайди ва иккала карточкани қайта текширади', () {
    final src = File('lib/features/home/home_screen.dart').readAsStringSync();
    expect(src.contains('addListener(_onHomeControllerChanged)'), isTrue);
    expect(src.contains('removeListener(_onHomeControllerChanged)'), isTrue);
    final i = src.indexOf('void _onHomeControllerChanged()');
    final body = src.substring(i, src.indexOf('Future<void> _resolveInsuranceCard', i));
    expect(body.contains('_resolveInsuranceCard(refresh: true)'), isTrue);
    expect(body.contains('_resolveHolidayCards()'), isTrue);
  });
}
