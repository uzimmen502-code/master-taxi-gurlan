// Маҳсулот видеоси ≤10 с (эга 2026-12-07, Б варианти): чегара, белги маълумоти, клип майдонлари, байроқ, паритет.
import 'dart:io';

import 'package:ava_gurlan/features/tv_market/models/product_video.dart';
import 'package:ava_gurlan/features/tv_market/models/tv_clip.dart';
import 'package:ava_gurlan/features/tv_market/services/product_video_access.dart';
import 'package:ava_gurlan/features/tv_market/services/tv_clip_link.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/server_checkout.dart';

TvClip _clip({bool productVideo = false, String kind = '', String linkId = ''}) => TvClip(
      id: 'c1',
      videoUrl: 'https://example.test/a.mp4',
      posterUrl: '',
      title: 't',
      price: 0,
      districtId: 'd',
      districtLabel: 'D',
      ownerPhone: '998900000000',
      ownerName: 'A',
      category: 'product',
      linkKind: kind,
      linkId: linkId,
      productVideo: productVideo,
    );

/// Сервер маҳсулот чегарасини ҳали қўшмаган чекаутда (ёки серверсиз) — skip; бор бўлса қатъий.
String? _productParitySkip() {
  final base = serverParitySkip;
  if (base != null) return base;
  final js = File('functions/tv_clip_limits.js').readAsStringSync();
  return js.contains('TV_CLIP_PRODUCT_MAX_SECONDS') ? null : 'серверда маҳсулот чегараси ҳали йўқ (сервер ярми бирлаштирилмаган)';
}

void main() {
  group('tvClipMaxSecondsFor — маҳсулот видеоси 10 с', () {
    test('productVideo: true → 10 (тури қандай бўлмасин)', () {
      for (final k in ['', 'wholesale_product', 'restaurant_item', 'realty_listing', 'ad']) {
        expect(tvClipMaxSecondsFor(k, productVideo: true), 10, reason: k);
      }
      expect(tvClipProductMaxUploadSeconds, 10);
    });

    test('sm_offer → доим 10 (байроқсиз ҳам)', () {
      expect(tvClipMaxSecondsFor('sm_offer'), 10);
      expect(TvClipLink.kindSmOffer, 'sm_offer');
    });

    test('эски чегаралар ўзгармаган: таом/кўчмас мулк 60, қолгани 600', () {
      expect(tvClipMaxSecondsFor('realty_listing'), 60);
      expect(tvClipMaxSecondsFor('restaurant_item'), 60);
      for (final k in ['', 'ad', 'service', 'market_ad', 'restaurant', 'wholesale_product']) {
        expect(tvClipMaxSecondsFor(k), 600, reason: k);
      }
    });
  });

  group('productVideoDurationOk', () {
    test('чегара: 10.0 ва 10.25 ўтади, 10.5 рад, 0 рад', () {
      expect(productVideoDurationOk(const Duration(seconds: 10)), isTrue);
      expect(productVideoDurationOk(const Duration(milliseconds: 10250)), isTrue);
      expect(productVideoDurationOk(const Duration(milliseconds: 10251)), isFalse);
      expect(productVideoDurationOk(const Duration(milliseconds: 10500)), isFalse);
      expect(productVideoDurationOk(Duration.zero), isFalse);
      expect(productVideoDurationOk(const Duration(milliseconds: 1)), isTrue);
      expect(tvClipProductToleranceMs, 250);
    });
  });

  group('ProductVideoRef.fromMap', () {
    test('null / Map эмас / clipId йўқ ёки бўш → null', () {
      expect(ProductVideoRef.fromMap(null), isNull);
      expect(ProductVideoRef.fromMap('x'), isNull);
      expect(ProductVideoRef.fromMap(const {'posterUrl': 'p', 'seconds': 10}), isNull);
      expect(ProductVideoRef.fromMap(const {'clipId': '  '}), isNull);
      expect(ProductVideoRef.fromMap(const {'clipId': 5}), isNull);
    });

    test('тўлиқ шакл ва ёрлиқ', () {
      final r = ProductVideoRef.fromMap(const {'clipId': 'c1', 'posterUrl': 'https://p', 'seconds': 10})!;
      expect([r.clipId, r.posterUrl, r.seconds, r.label], ['c1', 'https://p', 10, '0:10']);
      expect(ProductVideoRef.fromMap(const {'clipId': 'c', 'seconds': 7})!.label, '0:07');
      expect(ProductVideoRef.fromMap(const {'clipId': 'c', 'seconds': 7.4})!.seconds, 7);
    });

    test('давомийлик номаълум (0 / йўқ / манфий / тур нотўғри) → ёрлиқ бўш', () {
      expect(ProductVideoRef.fromMap(const {'clipId': 'c', 'seconds': 0})!.label, '');
      expect(ProductVideoRef.fromMap(const {'clipId': 'c'})!.label, '');
      expect(ProductVideoRef.fromMap(const {'clipId': 'c', 'seconds': -3})!.seconds, 0);
      expect(ProductVideoRef.fromMap(const {'clipId': 'c', 'seconds': '10'})!.seconds, 0);
    });
  });

  group('TvClip.productVideo / productVideoSeconds', () {
    test('toMap: productVideo фақат true бўлса ёзилади; productVideoSeconds ҳеч қачон ёзилмайди', () {
      expect(_clip(productVideo: true).toMap()['productVideo'], isTrue);
      expect(_clip().toMap().containsKey('productVideo'), isFalse);
      expect(_clip(productVideo: true).toMap().containsKey('productVideoSeconds'), isFalse);
    });

    test('fromMap: фақат `true` қабул қилинади; сония сон бўлса ўқилади', () {
      expect(TvClip.fromMap('x', const {'productVideo': true}).productVideo, isTrue);
      expect(TvClip.fromMap('x', const {'productVideo': 'true'}).productVideo, isFalse);
      expect(TvClip.fromMap('x', const {}).productVideo, isFalse);
      expect(TvClip.fromMap('x', const {'productVideoSeconds': 9.8}).productVideoSeconds, 9.8);
      expect(TvClip.fromMap('x', const {'productVideoSeconds': 10}).productVideoSeconds, 10.0);
      expect(TvClip.fromMap('x', const {'productVideoSeconds': 'x'}).productVideoSeconds, 0);
    });

    test('sm_offer боғлаши toMap\'да сақланади', () {
      final m = _clip(productVideo: true, kind: 'sm_offer', linkId: 'ps_k_s1').toMap();
      expect([m['linkKind'], m['linkId'], m['productVideo']], ['sm_offer', 'ps_k_s1', true]);
    });
  });

  group('ProductVideoAccess — fail closed', () {
    tearDown(ProductVideoAccessService.debugReset);

    test('fromResponse: ok/enabled бўлмаса ўчиқ', () {
      expect(ProductVideoAccess.fromResponse(null).enabled, isFalse);
      expect(ProductVideoAccess.fromResponse(const {'enabled': true}).enabled, isFalse, reason: 'ok йўқ');
      expect(ProductVideoAccess.fromResponse(const {'ok': true, 'enabled': false}).enabled, isFalse);
      final on = ProductVideoAccess.fromResponse(const {'ok': true, 'enabled': true, 'stage': 'pilot', 'maxSeconds': 10});
      expect([on.enabled, on.stage, on.maxSeconds], [true, 'pilot', 10]);
    });

    test('хато → ўчиқ ва кешланмайди; муваффақият кешланади', () async {
      var calls = 0;
      ProductVideoAccessService.debugFetchOverride = () async {
        calls++;
        throw StateError('network');
      };
      expect((await ProductVideoAccessService.get()).enabled, isFalse);
      expect(ProductVideoAccessService.cached, isNull);
      ProductVideoAccessService.debugFetchOverride = () async {
        calls++;
        return const ProductVideoAccess(enabled: true, stage: 'public');
      };
      expect(await ProductVideoAccessService.enabled(), isTrue);
      expect(await ProductVideoAccessService.enabled(), isTrue);
      expect(calls, 2, reason: 'иккинчи сўров кешдан');
    });
  });

  test('экран чегарани клип тури ВА маҳсулот байроғидан олади', () {
    final screen = File('lib/features/tv_market/screens/tv_publish_screen.dart').readAsStringSync();
    expect(screen, contains('tvClipMaxSecondsFor(widget.linkKind, productVideo: _productVideo)'));
    expect(screen, contains('productVideo: _productVideo,'), reason: 'клип яратишда байроқ ёзилади');
  });

  test('сервер чегараси (functions/tv_clip_limits.js) клиент билан мос', skip: _productParitySkip(), () {
    final js = File('functions/tv_clip_limits.js').readAsStringSync();
    final max = RegExp(r'const TV_CLIP_PRODUCT_MAX_SECONDS = (\d+);').firstMatch(js);
    final tol = RegExp(r'const TV_CLIP_PRODUCT_TOLERANCE_MS = (\d+);').firstMatch(js);
    final kind = RegExp(r"const PRODUCT_LINK_KIND_SM = '([a-z_]+)';").firstMatch(js);
    expect(max, isNotNull, reason: 'TV_CLIP_PRODUCT_MAX_SECONDS йўқ');
    expect(tol, isNotNull, reason: 'TV_CLIP_PRODUCT_TOLERANCE_MS йўқ');
    expect(int.parse(max!.group(1)!), tvClipProductMaxUploadSeconds);
    expect(int.parse(tol!.group(1)!), tvClipProductToleranceMs);
    expect(kind?.group(1), tvClipLinkKindSmOffer);
  });
}
