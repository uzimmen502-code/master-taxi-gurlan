// AVAGram лайк кўзгуси (эга 2026-12-15): байроқ ўчиқ — бугунги йўл; ёқиқ — 30 тадан битта сўров;
// кўзгу ўқилмаса — бугунги йўл; лайк босилгандан кейин маҳаллий ҳолат эски кўзгудан устун.
import 'package:ava_gurlan/features/tv_market/services/tv_liked_mirror.dart';
import 'package:flutter_test/flutter_test.dart';

const _me = '998901112233';

List<String> _ids(int n) => [for (var i = 0; i < n; i++) 'c$i'];

/// Сохта манбалар: чақирувлар саналади.
class _Fakes {
  _Fakes({this.mirror = const {}, this.perClipResult = const {}, this.mirrorThrows = false});

  final Set<String> mirror;
  final Set<String> perClipResult;
  final bool mirrorThrows;
  final queries = <List<String>>[];
  var perClipCalls = 0;

  Future<Iterable<String>> query(List<String> part) async {
    queries.add(part);
    if (mirrorThrows) throw StateError('permission-denied');
    return part.where(mirror.contains);
  }

  Future<Set<String>> perClip() async {
    perClipCalls++;
    return {...perClipResult};
  }

  Future<Set<String>> resolve(List<String> ids, {required bool on, String likerId = _me}) => tvResolveLikedClipIds(
        likerId: likerId,
        ids: ids,
        mirrorOn: on,
        queryMirror: query,
        perClip: perClip,
      );
}

void main() {
  setUp(() {
    TvRecentLikeToggles.debugReset();
    TvLikedMirrorFlag.debugReset();
  });

  group('tvResolveLikedClipIds — манба танлови', () {
    test('байроқ ЎЧИҚ → бугунги йўл (ҳар клипга ҳужжат), кўзгу сўрови йўқ', () async {
      final f = _Fakes(mirror: {'c1'}, perClipResult: {'c2'});
      final r = await f.resolve(_ids(16), on: false);
      expect(r, {'c2'});
      expect(f.perClipCalls, 1);
      expect(f.queries, isEmpty);
    });

    test('байроқ ЁҚИҚ, 16 та → БИТТА сўров, бугунги йўл чақирилмайди', () async {
      final f = _Fakes(mirror: {'c3', 'c15', 'x'});
      final r = await f.resolve(_ids(16), on: true);
      expect(r, {'c3', 'c15'});
      expect(f.queries.length, 1);
      expect(f.queries.single.length, 16);
      expect(f.perClipCalls, 0);
    });

    test('чегара: 30 → 1 сўров; 31 → 2; 61 → 3 (ҳар бири ≤ 30)', () async {
      for (final (n, want) in [(30, 1), (31, 2), (61, 3), (1, 1)]) {
        final f = _Fakes(mirror: {'c0', 'c${n - 1}'});
        final r = await f.resolve(_ids(n), on: true);
        expect(f.queries.length, want, reason: 'n=$n');
        expect(f.queries.every((q) => q.length <= kTvLikedMirrorChunk), isTrue, reason: 'n=$n');
        expect(f.queries.expand((q) => q).toSet(), _ids(n).toSet(), reason: 'n=$n');
        expect(r, {'c0', 'c${n - 1}'}, reason: 'n=$n');
      }
    });

    test('бўш рўйхат → сўров йўқ', () async {
      final f = _Fakes();
      expect(await f.resolve(const [], on: true), isEmpty);
      expect(f.queries, isEmpty);
    });

    test('кўзгу ўқилмаса (масалан rules ҳали йўқ) → бугунги йўлга қайтади', () async {
      final f = _Fakes(mirrorThrows: true, perClipResult: {'c4'});
      final r = await f.resolve(_ids(40), on: true);
      expect(r, {'c4'});
      expect(f.perClipCalls, 1);
    });
  });

  group('TvRecentLikeToggles — лайкдан кейин маҳаллий ҳолат', () {
    test('лайк олинган, кўзгу ҳали эски → натижада ЙЎҚ; босилган, кўзгу ҳали йўқ → БОР', () async {
      TvRecentLikeToggles.record(likerId: _me, clipId: 'c1', liked: false);
      TvRecentLikeToggles.record(likerId: _me, clipId: 'c2', liked: true);
      final f = _Fakes(mirror: {'c1', 'c3'});
      expect(await f.resolve(_ids(5), on: true), {'c2', 'c3'});
    });

    test('сўров лайкдан ОЛДИН кетиб, кейин қайтса ҳам маҳаллий натижа устун', () async {
      final f = _Fakes(mirror: {'c1'});
      final pending = tvResolveLikedClipIds(
        likerId: _me,
        ids: _ids(3),
        mirrorOn: true,
        queryMirror: (part) async {
          await Future<void>.delayed(Duration.zero);
          return f.query(part);
        },
        perClip: f.perClip,
      );
      TvRecentLikeToggles.record(likerId: _me, clipId: 'c1', liked: false);
      expect(await pending, isEmpty);
    });

    test('сўралмаган клип қўшилмайди; бошқа фойдаланувчига таъсир йўқ; муддати ўтгани эътиборсиз', () {
      final t0 = DateTime(2026, 12, 15, 10);
      TvRecentLikeToggles.record(likerId: _me, clipId: 'cZ', liked: true, now: t0);
      TvRecentLikeToggles.record(likerId: _me, clipId: 'c1', liked: false, now: t0);
      expect(TvRecentLikeToggles.overlay(likerId: _me, ids: ['c1'], fromMirror: {'c1'}, now: t0), isEmpty);
      expect(TvRecentLikeToggles.overlay(likerId: '998907778899', ids: ['c1'], fromMirror: {'c1'}, now: t0), {'c1'});
      final late = t0.add(TvRecentLikeToggles.keepFor + const Duration(seconds: 1));
      expect(TvRecentLikeToggles.overlay(likerId: _me, ids: ['c1', 'cZ'], fromMirror: {'c1'}, now: late), {'c1'});
    });

    test('байроқ ЎЧИҚ йўлда маҳаллий қатлам қўлланмайди (бугунги йўл айнан)', () async {
      TvRecentLikeToggles.record(likerId: _me, clipId: 'c1', liked: false);
      final f = _Fakes(perClipResult: {'c1'});
      expect(await f.resolve(_ids(2), on: false), {'c1'});
    });
  });

  group('TvLikedMirrorFlag', () {
    test('parse: фақат айнан true ёқади', () {
      expect(TvLikedMirrorFlag.parse(null), isFalse);
      expect(TvLikedMirrorFlag.parse(const {}), isFalse);
      expect(TvLikedMirrorFlag.parse(const {'likedMirrorRead': 'true'}), isFalse);
      expect(TvLikedMirrorFlag.parse(const {'likedMirrorRead': 1}), isFalse);
      expect(TvLikedMirrorFlag.parse(const {'likedMirrorRead': true}), isTrue);
    });

    test('маълум эмас → ўчиқ (кутмайди), фонда ўқилгач → ёқиқ; кейинги чақирув қайта ўқимайди', () async {
      var fetches = 0;
      TvLikedMirrorFlag.debugFetchOverride = () async {
        fetches++;
        return true;
      };
      expect(TvLikedMirrorFlag.current(), isFalse);
      await TvLikedMirrorFlag.debugSettle();
      expect(TvLikedMirrorFlag.current(), isTrue);
      expect(TvLikedMirrorFlag.current(), isTrue);
      await TvLikedMirrorFlag.debugSettle();
      expect(fetches, 1);
    });

    test('ўқиш хатоси → ўчиқ қолади, хато кешланмайди (кейинги чақирувда қайта уринади)', () async {
      var fetches = 0;
      TvLikedMirrorFlag.debugFetchOverride = () async {
        fetches++;
        throw StateError('offline');
      };
      expect(TvLikedMirrorFlag.current(), isFalse);
      await TvLikedMirrorFlag.debugSettle();
      expect(TvLikedMirrorFlag.current(), isFalse);
      await TvLikedMirrorFlag.debugSettle();
      expect(fetches, 2);
    });

    test('ёқиқдан кейин ўчирилса — янгиланишда ўчади', () async {
      TvLikedMirrorFlag.debugSet(true);
      expect(TvLikedMirrorFlag.current(), isTrue);
      TvLikedMirrorFlag.debugReset();
      TvLikedMirrorFlag.debugFetchOverride = () async => false;
      TvLikedMirrorFlag.current();
      await TvLikedMirrorFlag.debugSettle();
      expect(TvLikedMirrorFlag.current(), isFalse);
    });
  });
}
