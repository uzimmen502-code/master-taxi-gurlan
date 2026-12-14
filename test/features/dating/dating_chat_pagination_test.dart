// Тезлик аудити 2-тўлқин (эга 2026-12-15), 3-банд — танишув чати: 500 та ЭНГ ЭСКИ хабарни тинглаган
// listener ҳар юборишда (2 та setState) 2 марта қайта уланарди. Энди битта барқарор listener — энг янги
// 50 та; эскилари «Олдинги хабарлар» билан бетма-бет, ойна сурилганда хабар йўқолмайди.

import 'dart:async';

import 'package:ava_gurlan/features/dating/screens/dating_chat_screen.dart';
import 'package:ava_gurlan/models/dating_match.dart';
import 'package:ava_gurlan/repositories/dating_repository.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

final _t0 = DateTime(2026, 12, 1, 9);

DatingMessage _m(int i) => DatingMessage(
      id: 'm$i',
      senderId: i.isEven ? 'me' : 'other',
      text: 'msg $i',
      createdAt: _t0.add(Duration(minutes: i)),
    );

/// [from]..[to] оралиғи — янгидан эскига (репозиторий тартиби).
List<DatingMessage> _range(int from, int to) => [for (var i = to; i >= from; i--) _m(i)];

class _Dating extends Fake implements DatingRepository {
  int watchCalls = 0;
  int? watchLimit;
  final live = StreamController<List<DatingMessage>>.broadcast();
  final olderBefore = <DateTime>[];
  int sent = 0;

  @override
  Stream<List<DatingMessage>> watchLatestMessages(
    String matchId, {
    int limit = DatingRepository.datingChatPageSize,
  }) {
    watchCalls++;
    watchLimit = limit;
    return live.stream;
  }

  @override
  Future<List<DatingMessage>> fetchOlderMessages(
    String matchId, {
    required DateTime before,
    int limit = DatingRepository.datingChatPageSize,
  }) async {
    olderBefore.add(before);
    // 1..20 — бор-йўғи 20 та эски хабар (бет тўлмайди → охири).
    return [
      for (var i = 20; i >= 1; i--)
        if (_m(i).createdAt!.isBefore(before)) _m(i),
    ];
  }

  @override
  Future<void> sendMessage({
    required String matchId,
    required String senderId,
    required String text,
  }) async {
    sent++;
  }
}

const _match = DatingMatch(id: 'match1', users: ['me', 'other'], userNames: {'other': 'Malika'});

Future<_Dating> _open(WidgetTester tester) async {
  tester.view.physicalSize = const Size(420 * 2, 900 * 2);
  tester.view.devicePixelRatio = 2;
  addTearDown(tester.view.reset);
  final repo = _Dating();
  await tester.pumpWidget(MaterialApp(
    home: DatingChatScreen(myUid: 'me', match: _match, repository: repo),
  ));
  return repo;
}

Finder get _list => find.descendant(of: find.byType(ListView), matching: find.byType(Scrollable)).first;

void main() {
  test('саҳифа ҳажми — 50', () {
    expect(DatingRepository.datingChatPageSize, 50);
  });

  testWidgets('битта listener, лимит 50; юборишда қайта уланмайди', (tester) async {
    final repo = await _open(tester);
    expect(repo.watchCalls, 1);
    expect(repo.watchLimit, 50);

    repo.live.add(_range(1, 3));
    await tester.pump();
    expect(find.text('msg 3'), findsOneWidget);
    expect(find.byKey(const ValueKey('dating_chat_load_older')), findsNothing, reason: 'ойна тўлмаган — эскиси йўқ');

    await tester.enterText(find.byType(TextField), 'Salom');
    await tester.tap(find.byIcon(Icons.send));
    await tester.pump();
    await tester.pump();
    expect(repo.sent, 1);
    expect(repo.watchCalls, 1, reason: 'аввал ҳар юборишда listener 2 марта қайта очиларди');
  });

  testWidgets('«Олдинги хабарлар»: курсор — энг эски кўрсатилган; бет тўлмаса тугма йўқолади', (tester) async {
    final repo = await _open(tester);
    repo.live.add(_range(21, 70)); // 50 та — ойна тўла
    await tester.pump();
    expect(find.text('msg 70'), findsOneWidget);

    final older = find.byKey(const ValueKey('dating_chat_load_older'));
    await tester.scrollUntilVisible(older, 400, scrollable: _list);
    await tester.tap(older);
    await tester.pump();
    await tester.pump();
    expect(repo.olderBefore, [_m(21).createdAt]);

    await tester.scrollUntilVisible(find.text('msg 1'), 400, scrollable: _list);
    expect(find.text('msg 1'), findsOneWidget);
    expect(older, findsNothing, reason: '20 та келди (< 50) — бошқа эски хабар йўқ');
    expect(repo.watchCalls, 1);
  });

  testWidgets('янги хабар ойнани сурса — энг эскиси йўқолмайди, кейинги бет ундан бошланади', (tester) async {
    final repo = await _open(tester);
    repo.live.add(_range(21, 70));
    await tester.pump();
    repo.live.add(_range(22, 71)); // m71 келди, m21 ойнадан чиқди
    await tester.pump();

    final older = find.byKey(const ValueKey('dating_chat_load_older'));
    await tester.scrollUntilVisible(older, 400, scrollable: _list);
    expect(find.text('msg 21'), findsOneWidget, reason: 'ойнадан сурилган хабар рўйхатда қолади');
    await tester.tap(older);
    await tester.pump();
    await tester.pump();
    expect(repo.olderBefore, [_m(21).createdAt]);
  });
}
