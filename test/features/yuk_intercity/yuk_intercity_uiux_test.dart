// Эга 2026-11-30: шаҳарлараро юк экрани — янги ёруғ кўриниш (мантиқ ўзгармади).
import 'package:ava_gurlan/features/yuk_intercity/models/yuk_listing.dart';
import 'package:ava_gurlan/features/yuk_intercity/repositories/yuk_listings_repository.dart';
import 'package:ava_gurlan/features/yuk_intercity/screens/yuk_intercity_board.dart';
import 'package:ava_gurlan/features/yuk_intercity/yuk_birja_store.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _Repo implements YukListingsRepository {
  _Repo(this.items);
  final List<YukListing> items;
  @override
  Stream<List<YukListing>> watchActive({int limit = YukListingsRepository.activeWatchLimit}) => Stream.value(items);
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

YukListing _l(String id, YukListingType t, String owner) => YukListing(
    id: id, type: t, from: 'Гурлан', to: 'Тошкент', stops: const [], vehicleType: 'fura', ownerId: owner, ownerName: 'A',
    phone: owner, status: YukListingStatus.active, weightKg: 100, capacityKg: 1000, freeSpaceKg: 500);

Future<void> _pump(WidgetTester t, List<YukListing> items) async {
  await t.binding.setSurfaceSize(const Size(1000, 3000));
  addTearDown(() => t.binding.setSurfaceSize(null));
  final store = YukBirjaStore(repository: _Repo(items));
  await t.pumpWidget(MaterialApp(home: Scaffold(body: YukIntercityBoard(ownerId: '998900000001', ownerName: 'S', ownerPhone: '998900000001', store: store))));
  // pumpAndSettle эмас: юкланиш индикатори/таймер чексиз анимация беради.
  for (var i = 0; i < 5; i++) {
    await t.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  testWidgets('таништирув, амаллар, қидирув, турлар; карточка: бегонага «Қўнғироқ», ўзиникига «Таҳрирлаш/Келишилди»', (t) async {
    await _pump(t, [_l('a', YukListingType.cargo, '998901112233'), _l('b', YukListingType.truck, '998900000001')]);
    for (final k in ['yuk_intro', 'yuk_action_cargo', 'yuk_action_truck', 'yuk_search_card', 'yuk_tab_all', 'yuk_results_line']) {
      expect(find.byKey(ValueKey(k)), findsOneWidget, reason: k);
    }
    expect(find.byKey(const ValueKey('yuk_call_a')), findsOneWidget);
    expect(find.byKey(const ValueKey('yuk_call_b')), findsNothing, reason: 'ўз эълонига қўнғироқ йўқ');
    await t.tap(find.byKey(const ValueKey('yuk_tab_truck')));
    await t.pump(const Duration(milliseconds: 300));
    expect(find.byKey(const ValueKey('yuk_card_a')), findsNothing);
    expect(find.byKey(const ValueKey('yuk_card_b')), findsOneWidget);
  });

  testWidgets('эълон йўқ — тушунтириш ва эълон бериш тугмалари', (t) async {
    await _pump(t, const []);
    expect(find.byKey(const ValueKey('yuk_empty')), findsOneWidget);
  });

  testWidgets('йўналишни алмаштириш ва «Бугун» кун тугмаси', (t) async {
    await _pump(t, const []);
    await t.enterText(find.byKey(const ValueKey('yuk_from_field')), 'Урганч');
    await t.enterText(find.byKey(const ValueKey('yuk_to_field')), 'Хива');
    await t.tap(find.byKey(const ValueKey('yuk_swap')));
    await t.pump();
    expect(t.widget<TextField>(find.byKey(const ValueKey('yuk_from_field'))).controller!.text, 'Хива');
    await t.tap(find.byKey(const ValueKey('yuk_day_today')));
    await t.pump();
    expect(t.widget<ChoiceChip>(find.byKey(const ValueKey('yuk_day_today'))).selected, isTrue);
  });
}
