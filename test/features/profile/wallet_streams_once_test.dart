// Тезлик аудити 2-тўлқин (эга 2026-12-15), 1-банд — ҳамён: ledger сўрови (≤200 ҳужжат) ҳар build'да
// янги `since` билан қайта очиларди; қолдиқ, Telegram ва қурилма чеклови учун ҳар бири ўз `users/{uid}`
// listener'ини build'да очарди. Энди: битта user оқими (экранда), ledger оқими state'да, `since` кун бўйича.

import 'package:ava_gurlan/core/utils/formatters.dart';
import 'package:ava_gurlan/features/profile/widgets/wallet_ledger_list.dart';
import 'package:ava_gurlan/features/profile/widgets/wallet_section.dart';
import 'package:ava_gurlan/models/wallet_ledger_entry.dart';
import 'package:ava_gurlan/repositories/device_binding_repository.dart';
import 'package:ava_gurlan/repositories/user_repository.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

class _Users extends Fake implements UserRepository {
  final ledgerCalls = <DateTime>[];
  int balanceCalls = 0;

  @override
  Stream<List<WalletLedgerEntry>> watchWalletLedgerSince(
    String uid, {
    required DateTime since,
    int limit = 200,
  }) {
    ledgerCalls.add(since);
    return Stream.value(const <WalletLedgerEntry>[]);
  }

  @override
  Stream<({int bonus, int incentive})> watchWalletBalances(String uid) {
    balanceCalls++;
    return const Stream.empty();
  }
}

Widget _host(UserRepository users, Widget child) => Provider<UserRepository>.value(
      value: users,
      child: MaterialApp(home: Scaffold(body: SingleChildScrollView(child: child))),
    );

void main() {
  group('walletLedgerSince — кун бўйича калит', () {
    test('бир кун ичида бир хил қиймат; эртасига — бошқа', () {
      final morning = walletLedgerSince(5, now: DateTime(2026, 12, 15, 9, 1));
      final evening = walletLedgerSince(5, now: DateTime(2026, 12, 15, 23, 59, 59));
      final nextDay = walletLedgerSince(5, now: DateTime(2026, 12, 16, 0, 0, 1));
      expect(morning, DateTime(2026, 12, 10));
      expect(evening, morning);
      expect(nextDay, DateTime(2026, 12, 11));
      expect(nextDay == morning, isFalse);
    });

    test('ой ва йил чегараси', () {
      expect(walletLedgerSince(5, now: DateTime(2026, 1, 3, 12)), DateTime(2025, 12, 29));
      expect(walletLedgerSince(30, now: DateTime(2026, 3, 1, 8)), DateTime(2026, 1, 30));
    });
  });

  group('WalletLedgerList — оқим state\'да', () {
    testWidgets('қайта чизишда (бир кун ичида) ledger сўрови қайта очилмайди', (tester) async {
      final users = _Users();
      for (final hour in [9, 12, 15, 18, 21]) {
        await tester.pumpWidget(_host(
          users,
          WalletLedgerList(
            uid: '998901234567',
            since: walletLedgerSince(5, now: DateTime(2026, 12, 15, hour)),
          ),
        ));
        await tester.pump();
      }
      expect(users.ledgerCalls, hasLength(1), reason: 'аввал ҳар build — янги `since` — янги сўров эди');
      expect(find.text('wlt_ledger_empty'), findsOneWidget);
    });

    testWidgets('кун ёки uid ўзгарса — янги сўров', (tester) async {
      final users = _Users();
      Future<void> pumpWith(String uid, DateTime now) async {
        await tester.pumpWidget(_host(users, WalletLedgerList(uid: uid, since: walletLedgerSince(5, now: now))));
        await tester.pump();
      }

      await pumpWith('998901234567', DateTime(2026, 12, 15, 10));
      await pumpWith('998901234567', DateTime(2026, 12, 16, 10));
      await pumpWith('998907654321', DateTime(2026, 12, 16, 10));
      expect(users.ledgerCalls, [DateTime(2026, 12, 10), DateTime(2026, 12, 11), DateTime(2026, 12, 11)]);
    });
  });

  group('WalletSection — экраннинг битта user оқимидан', () {
    testWidgets('қолдиқ узатилган маълумотдан; янгиланишда listener очилмайди', (tester) async {
      final users = _Users();
      Future<void> pumpWith(Map<String, dynamic>? data) async {
        await tester.pumpWidget(_host(users, WalletSection(phone: '998901234567', userData: data)));
        await tester.pump();
      }

      await pumpWith(null);
      expect(find.textContaining(formatPrice(0), findRichText: true), findsOneWidget);
      await pumpWith({'bonusBalance': 12000, 'incentiveBalance': 3000});
      expect(find.textContaining(formatPrice(15000), findRichText: true), findsOneWidget);
      expect(find.byKey(const ValueKey('wallet_incentive_part')), findsOneWidget);
      await pumpWith({'bonusBalance': 12500, 'incentiveBalance': 0});
      expect(find.textContaining(formatPrice(12500), findRichText: true), findsOneWidget);
      expect(find.byKey(const ValueKey('wallet_incentive_part')), findsNothing);

      expect(users.balanceCalls, 0, reason: 'қолдиқ учун алоҳида `users/{uid}` listener йўқ');
      expect(users.ledgerCalls, hasLength(1), reason: 'қолдиқ ўзгарганда ledger сўрови қайта очилмайди');
    });
  });

  group('ягона манба — соф функциялар', () {
    test('UserRepository.walletBalancesFromData', () {
      expect(UserRepository.walletBalancesFromData(null), (bonus: 0, incentive: 0));
      expect(
        UserRepository.walletBalancesFromData({'bonusBalance': 1500.0, 'incentiveBalance': 200}),
        (bonus: 1500, incentive: 200),
      );
    });

    test('DeviceBindingRepository.deviceTrustLimitedFrom', () {
      expect(DeviceBindingRepository.deviceTrustLimitedFrom(null), isFalse);
      expect(DeviceBindingRepository.deviceTrustLimitedFrom({'security': 'x'}), isFalse);
      expect(
        DeviceBindingRepository.deviceTrustLimitedFrom({
          'security': {'deviceTrustMode': 'full'},
        }),
        isFalse,
      );
      expect(
        DeviceBindingRepository.deviceTrustLimitedFrom({
          'security': {'deviceTrustMode': 'limited'},
        }),
        isTrue,
      );
      final future = Timestamp.fromDate(DateTime.now().add(const Duration(hours: 1)));
      final past = Timestamp.fromDate(DateTime.now().subtract(const Duration(hours: 1)));
      expect(
        DeviceBindingRepository.deviceTrustLimitedFrom({
          'security': {'deviceTrustMode': 'limited', 'deviceTrustUntil': future},
        }),
        isTrue,
      );
      expect(
        DeviceBindingRepository.deviceTrustLimitedFrom({
          'security': {'deviceTrustMode': 'limited', 'deviceTrustUntil': past},
        }),
        isFalse,
      );
    });
  });
}
