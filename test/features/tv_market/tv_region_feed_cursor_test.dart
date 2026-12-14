// Тезлик аудити 12-14, P0-7 (эга 2026-12-15 «2-тўлқин»): AVAGram вилоят режими — ҳар туман ўз курсори билан,
// ҳар ҳужжат БИР марта ўқилади (аввал ҳар «яна юклаш»да чегара 40 тага ошиб, олдингилари қайта ўқиларди — квадрат).
import 'package:ava_gurlan/features/tv_market/models/tv_clip.dart';
import 'package:ava_gurlan/features/tv_market/repositories/tv_clips_repository.dart';
import 'package:flutter_test/flutter_test.dart';

TvClip _clip(String id, String district, DateTime at) => TvClip(
      id: id,
      videoUrl: 'https://v/$id.mp4',
      posterUrl: '',
      title: id,
      price: 0,
      districtId: district,
      districtLabel: district,
      ownerPhone: '998900000000',
      ownerName: 'A',
      category: 'product',
      createdAt: at,
    );

/// Туман бўйича `createdAt desc` тартибли сохта Firestore; ўқилган ҳужжатлар ва сўровларни санайди.
class _FakeDistricts {
  _FakeDistricts(Map<String, int> counts) {
    final base = DateTime(2026, 12, 15);
    var minute = 0;
    // Туманлар аралаш вақтларда (умумий тартиб туманлар бўйлаб сакраб юради).
    for (var i = 0; i < 100; i++) {
      for (final e in counts.entries) {
        final list = byDistrict.putIfAbsent(e.key, () => []);
        if (list.length < e.value) list.add(_clip('${e.key}_$i', e.key, base.subtract(Duration(minutes: minute++))));
      }
    }
  }

  final byDistrict = <String, List<TvClip>>{};
  int docsRead = 0;
  int queries = 0;
  final readIds = <String>[];

  List<TvClip> get all => [for (final l in byDistrict.values) ...l]
    ..sort((a, b) => b.createdAt!.compareTo(a.createdAt!));

  Future<({List<TvClip> clips, Object? cursor, int raw})> fetch(String d, Object? cursor, int limit) async {
    queries++;
    final list = byDistrict[d] ?? const <TvClip>[];
    final start = cursor is int ? cursor : 0;
    final page = list.skip(start).take(limit).toList();
    docsRead += page.length;
    readIds.addAll(page.map((c) => c.id));
    return (clips: page, cursor: start + page.length, raw: page.length);
  }
}

void main() {
  test('ҳар ҳужжат бир марта ўқилади; саҳифалар — умумий `createdAt` тартибида кетма-кет, такрорсиз', () async {
    final db = _FakeDistricts({'gurlan': 23, 'urganch': 9, 'xiva': 14});
    final state = TvRegionFeedCursor(regionId: 'xorazm', districtsOf: (_) async => ['gurlan', 'urganch', 'xiva']);
    const limit = 5;
    final expected = db.all;
    final shown = <String>[];
    var pages = 0;
    var hasMore = true;
    while (hasMore) {
      final batch = await state.next(limit, db.fetch);
      pages++;
      // Саҳифа ичида аралаштирилади — тўплам сифатида айнан кейинги [limit] та энг янгиси.
      final want = expected.skip(shown.length).take(limit).map((c) => c.id).toSet();
      expect(batch.clips.map((c) => c.id).toSet(), want, reason: 'саҳифа $pages');
      shown.addAll(batch.clips.map((c) => c.id));
      hasMore = batch.hasMore;
      expect(pages, lessThan(50));
    }
    expect(shown.length, expected.length);
    expect(shown.toSet().length, shown.length, reason: 'такрор йўқ');
    expect(db.docsRead, expected.length, reason: 'ҳар ҳужжат бир марта (аввал — квадрат)');
    expect(db.readIds.toSet().length, db.readIds.length);
  });

  test('аввалги усулга нисбатан: 3 туман × 60, 3 саҳифа (40 тадан) — 180 ўқиш (аввал 3 × (40+80+120) = 720)', () async {
    final db = _FakeDistricts({'a': 60, 'b': 60, 'c': 60});
    final state = TvRegionFeedCursor(regionId: 'r', districtsOf: (_) async => ['a', 'b', 'c']);
    for (var i = 0; i < 3; i++) {
      final page = await state.next(40, db.fetch);
      expect(page.clips.length, 40);
    }
    // Ҳар ҳужжат бир марта: барча 180 та (захирада 60 таси ҳали кўрсатилмаган).
    expect(db.docsRead, 180);
    const oldQuadratic = 3 * (40 + 80 + 120);
    expect(db.docsRead, lessThan(oldQuadratic));
  });

  test('туман тугаса қайта сўралмайди; ҳаммаси тугагач hasMore = false', () async {
    final db = _FakeDistricts({'a': 2, 'b': 7});
    final state = TvRegionFeedCursor(regionId: 'r', districtsOf: (_) async => ['a', 'b']);
    final p1 = await state.next(5, db.fetch);
    expect(p1.clips.length, 5);
    expect(p1.hasMore, isTrue);
    final q1 = db.queries;
    final p2 = await state.next(5, db.fetch);
    expect(p2.clips.length, 4);
    expect(p2.hasMore, isFalse);
    expect(db.queries - q1, 1, reason: '«a» тугаган — фақат «b» сўралди');
  });

  test('параллел чақириқлар навбатда — курсор икки марта ишлатилмайди', () async {
    final db = _FakeDistricts({'a': 12, 'b': 12});
    final state = TvRegionFeedCursor(regionId: 'r', districtsOf: (_) async => ['a', 'b']);
    final pages = await Future.wait([state.next(4, db.fetch), state.next(4, db.fetch), state.next(4, db.fetch)]);
    final ids = [for (final p in pages) ...p.clips.map((c) => c.id)];
    expect(ids.length, 12);
    expect(ids.toSet().length, 12);
    expect(db.readIds.toSet().length, db.readIds.length);
  });

  test('туманлар йўқ — бўш саҳифа; бўш натижа эслаб қолинмайди', () async {
    var calls = 0;
    final db = _FakeDistricts({'a': 3});
    final state = TvRegionFeedCursor(
      regionId: 'r',
      districtsOf: (_) async => ++calls == 1 ? const <String>[] : const ['a'],
    );
    final empty = await state.next(5, db.fetch);
    expect(empty.clips, isEmpty);
    expect(empty.hasMore, isFalse);
    final next = await state.next(5, db.fetch);
    expect(next.clips.length, 3);
  });
}
