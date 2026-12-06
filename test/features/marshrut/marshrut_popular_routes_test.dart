// Аудит M5 (2026-12-07): маршрут таксидаги тезкор йўналишлар (Гурлан рўйхати) фақат фаол ҳудуди Гурлан бўлган
// фойдаланувчига; Тошкентдаги одамга «Гурлан бозори → Урганч» чиқмайди. Йўналиш ўйлаб топилмайди — бўш.
import 'package:ava_gurlan/features/marshrut/passenger/models/marshrut_route_pair.dart';
import 'package:ava_gurlan/features/marshrut/passenger/utils/marshrut_popular_routes.dart';
import 'package:ava_gurlan/features/marshrut/passenger/widgets/marshrut_direction_chips.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('MarshrutPopularRoutes.forDistrict', () {
    test('Гурлан — рўйхат', () {
      expect(MarshrutPopularRoutes.forDistrict('gurlan'), MarshrutPopularRoutes.routes);
      expect(MarshrutPopularRoutes.forDistrict(' gurlan '), MarshrutPopularRoutes.routes, reason: 'бўшлиқ');
    });

    test('бошқа ҳудуд — бўш (манфий)', () {
      expect(MarshrutPopularRoutes.forDistrict('chilonzor'), isEmpty);
      expect(MarshrutPopularRoutes.forDistrict('urganch'), isEmpty);
    });

    test('чегара: ҳудуд номаълум (бўш) — бўш', () {
      expect(MarshrutPopularRoutes.forDistrict(''), isEmpty);
    });
  });

  testWidgets('бошқа ҳудудда — фақат фойдаланувчининг ўз охирги йўналишлари', (t) async {
    const recent = MarshrutRoutePair(from: 'Юнусобод', to: 'Чилонзор');
    await t.pumpWidget(MaterialApp(
      home: Scaffold(
        body: MarshrutDirectionChips(
          recentRoutes: const [recent],
          popularRoutes: MarshrutPopularRoutes.forDistrict('chilonzor'),
          onRouteSelected: (_) {},
        ),
      ),
    ));
    expect(find.textContaining('Юнусобод'), findsOneWidget);
    expect(find.textContaining('Гурлан'), findsNothing);
  });
}
