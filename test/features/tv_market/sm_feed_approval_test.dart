// СМ таклифи видеоси (эга 2026-12-08): Супермаркетда дарҳол (`active`, tvAutoApprove'дан қатъи назар), AVAGram
// лентасига — фақат админ рухсати (`feedApproval == 'approved'`). Админ: «AVAGram'га (Супермаркет видеолари)».
import 'package:ava_gurlan/features/admin_web/widgets/product_video_stage_bar.dart';
import 'package:ava_gurlan/features/admin_web/widgets/sm_feed_clips_panel.dart';
import 'package:ava_gurlan/features/tv_market/models/tv_clip.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Finder _k(String k) => find.byKey(ValueKey(k));

class _Svc extends AdminProductVideoService {
  final lists = <String>[];
  final decisions = <(String, String, String)>[];
  Object? fail;

  @override
  Future<({List<Map<String, dynamic>> clips, String? nextCursor})> listSmFeedClips({String state = 'pending', String? cursor}) async {
    lists.add(state);
    return (
      clips: [
        {'clipId': 'c1', 'title': 'Гуруч Лазер', 'ownerName': 'Олтин Шоли', 'productId': 'ps_1', 'posterUrl': '', 'videoUrl': '',
          'districtId': 'gurlan', 'createdAtMs': DateTime(2026, 12, 8, 10, 5).millisecondsSinceEpoch, 'feedApproval': state,
          'feedApprovalReason': state == 'rejected' ? 'Сифатсиз' : ''},
      ],
      nextCursor: null,
    );
  }

  @override
  Future<String> setFeedApproval({required String clipId, required String decision, String reason = ''}) async {
    if (fail != null) throw fail!;
    decisions.add((clipId, decision, reason));
    return decision == 'approve' ? 'approved' : 'rejected';
  }
}

Future<_Svc> _open(WidgetTester t) async {
  await t.binding.setSurfaceSize(const Size(1000, 800));
  addTearDown(() => t.binding.setSurfaceSize(null));
  final s = _Svc();
  await t.pumpWidget(MaterialApp(home: Scaffold(body: SmFeedClipsPanel(service: s))));
  await t.pumpAndSettle();
  return s;
}

void main() {
  group('модел', () {
    TvClip clip(Map<String, dynamic> m) => TvClip.fromMap('x', {'status': 'active', ...m});

    test('feedHeld: фақат sm_offer ва рухсатсиз; бошқа клиплар — ўзгармайди', () {
      expect(clip({'linkKind': 'sm_offer', 'linkId': 'ps_1'}).feedHeld, isTrue, reason: 'майдон йўқ — кутилмоқда');
      expect(clip({'linkKind': 'sm_offer', 'linkId': 'ps_1', 'feedApproval': 'pending'}).feedHeld, isTrue);
      expect(clip({'linkKind': 'sm_offer', 'linkId': 'ps_1', 'feedApproval': 'rejected'}).feedHeld, isTrue);
      expect(clip({'linkKind': 'sm_offer', 'linkId': 'ps_1', 'feedApproval': 'approved'}).feedHeld, isFalse);
      expect(clip({'linkKind': 'restaurant', 'linkId': 'r1'}).feedHeld, isFalse);
      expect(clip({}).feedHeld, isFalse);
      expect(clip({'feedApproval': 'approved'}).feedApproval, 'approved');
    });

    test('клиент feedApproval ёзмайди (toMap)', () {
      final c = clip({'linkKind': 'sm_offer', 'linkId': 'ps_1', 'feedApproval': 'approved'});
      expect(c.toMap().containsKey('feedApproval'), isFalse);
      expect(c.copyWith(title: 'y').feedApproval, 'approved');
    });

    test('янги клип ҳолати: СМ маҳсулот видеоси доим active; қолганлари tvAutoApprove бўйича', () {
      expect(tvClipCreateStatus(linkKind: 'sm_offer', productVideo: true, autoApprove: false), 'active');
      expect(tvClipCreateStatus(linkKind: 'sm_offer', productVideo: false, autoApprove: false), 'pending');
      expect(tvClipCreateStatus(linkKind: '', productVideo: true, autoApprove: false), 'pending');
      expect(tvClipCreateStatus(linkKind: '', productVideo: false, autoApprove: true), 'active');
    });
  });

  group('админ панели', () {
    testWidgets('сукут — «Кутилмоқда»; «Рухсат» → approve, рўйхатдан чиқади', (t) async {
      final s = await _open(t);
      expect(s.lists, ['pending']);
      expect(find.text('Гуруч Лазер'), findsOneWidget);
      await t.tap(_k('smfeed_approve_c1'));
      await t.pumpAndSettle();
      expect(s.decisions.single, ('c1', 'approve', ''));
      expect(_k('smfeed_clip_c1'), findsNothing);
      expect(_k('smfeed_empty'), findsOneWidget);
    });

    testWidgets('«Рад» → сабаб ойнаси; бекор — ҳеч нарса; тасдиқ — reject + сабаб', (t) async {
      final s = await _open(t);
      await t.tap(_k('smfeed_reject_c1'));
      await t.pumpAndSettle();
      expect(_k('smfeed_reason_dialog'), findsOneWidget);
      await t.tap(find.text('Бекор'));
      await t.pumpAndSettle();
      expect(s.decisions, isEmpty);
      await t.tap(_k('smfeed_reject_c1'));
      await t.pumpAndSettle();
      await t.enterText(_k('smfeed_reason'), 'Сифатсиз видео');
      await t.tap(_k('smfeed_reason_ok'));
      await t.pumpAndSettle();
      expect(s.decisions.single, ('c1', 'reject', 'Сифатсиз видео'));
    });

    testWidgets('ҳолат фильтри: «Рад этилган» — сабаб кўринади, «Рад» тугмаси йўқ', (t) async {
      final s = await _open(t);
      await t.tap(_k('smfeed_state_rejected'));
      await t.pumpAndSettle();
      expect(s.lists, ['pending', 'rejected']);
      expect(find.text('Сабаб: Сифатсиз'), findsOneWidget);
      expect(_k('smfeed_reject_c1'), findsNothing);
      expect(_k('smfeed_approve_c1'), findsOneWidget);
    });

    test('сервер хато кодлари → админ матни (стек эмас)', () {
      expect(smFeedErrorText(FirebaseFunctionsException(code: 'failed-precondition', message: 'CLIP_NOT_SM_OFFER')),
          'Бу видео Супермаркет таклифига тегишли эмас.');
      expect(smFeedErrorText(FirebaseFunctionsException(code: 'not-found', message: 'CLIP_NOT_FOUND')), contains('топилмади'));
      expect(smFeedErrorText(FirebaseFunctionsException(code: 'invalid-argument', message: 'INVALID_REQUEST')), contains('нотўғри'));
      expect(smFeedErrorText(Exception('boom')), 'Амални бажариб бўлмади. Қайта уриниб кўринг.');
    });
  });
}
