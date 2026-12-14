// Тезлик аудити 12-14, P0-7 (эга 2026-12-15 «2-тўлқин»): AVAGram биринчи саҳифаси — CDN (асосий) ва Firestore
// (заҳира) параллел, аввал келган ЯРОҚЛИ жавоб кўрсатилади; CDN тез бўлса Firestore'га мурожаат йўқ.
import 'dart:async';

import 'package:ava_gurlan/features/tv_market/utils/tv_feed_first_page.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const never = Duration(hours: 1);

  test('CDN hedge ичида келди — фақат CDN, Firestore чақирилмайди (ўқиш 0)', () async {
    var fsCalls = 0;
    final r = await tvRaceFirstPage<String, String>(
      cdn: () async => 'cdn',
      firestore: () async {
        fsCalls++;
        return 'fs';
      },
      hedge: never,
    );
    expect(r.cdn, 'cdn');
    expect(r.firestore, isNull);
    expect(fsCalls, 0);
  });

  test('CDN секин — Firestore hedge\'дан кейин бошланади ва CDN тугамасдан кўрсатилади', () async {
    final cdnGate = Completer<String?>();
    var fsCalls = 0;
    final sw = Stopwatch()..start();
    final r = await tvRaceFirstPage<String, String>(
      cdn: () => cdnGate.future,
      firestore: () async {
        fsCalls++;
        return 'fs';
      },
      hedge: const Duration(milliseconds: 20),
    );
    expect(r.firestore, 'fs');
    expect(r.cdn, isNull);
    expect(cdnGate.isCompleted, isFalse, reason: 'секин йўл тугашини кутмади');
    expect(sw.elapsed, lessThan(const Duration(seconds: 2)), reason: 'аввал CDN 4 с timeout кутиларди');
    expect(fsCalls, 1);
    cdnGate.complete('cdn-late'); // кеч келган CDN ташланади
    await Future<void>.delayed(Duration.zero);
    expect(fsCalls, 1);
  });

  test('CDN кечикди, лекин Firestore\'дан аввал келди — CDN (асосий манба) кўрсатилади', () async {
    final fsGate = Completer<String>();
    var fsCalls = 0;
    final r = await tvRaceFirstPage<String, String>(
      cdn: () => Future<String?>.delayed(const Duration(milliseconds: 60), () => 'cdn'),
      firestore: () {
        fsCalls++;
        return fsGate.future;
      },
      hedge: const Duration(milliseconds: 10),
    );
    expect(r.cdn, 'cdn');
    expect(fsGate.isCompleted, isFalse, reason: 'секин Firestore кутилмади');
    expect(fsCalls, 1, reason: 'hedge ўтгач заҳира бир марта бошланган');
    fsGate.complete('fs');
  });

  test('CDN null (JSON йўқ/эскирган) — Firestore hedge\'ни кутмасдан дарҳол', () async {
    var fsCalls = 0;
    final r = await tvRaceFirstPage<String, String>(
      cdn: () async => null,
      firestore: () async {
        fsCalls++;
        return 'fs';
      },
      hedge: never,
    ).timeout(const Duration(seconds: 2));
    expect(r.firestore, 'fs');
    expect(fsCalls, 1);
  });

  test('CDN хатоси ҳам — Firestore (бир марта)', () async {
    var fsCalls = 0;
    final r = await tvRaceFirstPage<String, String>(
      cdn: () async => throw Exception('tarmoq'),
      firestore: () async {
        fsCalls++;
        return 'fs';
      },
      hedge: Duration.zero,
    );
    expect(r.firestore, 'fs');
    expect(fsCalls, 1);
  });

  test('Firestore хатоси — CDN кутилади ва у кўрсатилади', () async {
    final r = await tvRaceFirstPage<String, String>(
      cdn: () => Future<String?>.delayed(const Duration(milliseconds: 30), () => 'cdn'),
      firestore: () async => throw StateError('index'),
      hedge: Duration.zero,
    );
    expect(r.cdn, 'cdn');
  });

  test('иккаласи ҳам бермади — Firestore хатоси (экранда «Қайта уриниш»)', () async {
    await expectLater(
      tvRaceFirstPage<String, String>(
        cdn: () async => null,
        firestore: () async => throw StateError('offline'),
        hedge: never,
      ),
      throwsStateError,
    );
    await expectLater(
      tvRaceFirstPage<String, String>(
        cdn: () => Future<String?>.delayed(const Duration(milliseconds: 20), () => null),
        firestore: () async => throw StateError('offline'),
        hedge: Duration.zero,
      ),
      throwsStateError,
    );
  });

  test('сукут hedge — 700 мс (CDN 4 с timeout\'идан анча кам)', () {
    expect(kTvCdnHedgeDelay, const Duration(milliseconds: 700));
  });
}
