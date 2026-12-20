import 'dart:async';

import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/l10n/l10n_extension.dart';
import '../../../core/theme/ava_tokens.dart';
import '../../assistant/guide/ava_guide.dart';

/// «Келганда хабар беринг» (эга 2026-12-03): тугаган маҳсулотга — тўловсиз навбат; маҳсулот келганда сервер хабар
/// юборади (onSupermarketStockChange), харидор истаса оддий буюртма беради. Қурилмада эслаб қолинади (кўриниш учун).
class SmWaitlistService {
  SmWaitlistService({FirebaseFunctions? functions, Future<SharedPreferences> Function()? prefs})
      : _fns = functions,
        _prefs = prefs ?? SharedPreferences.getInstance;

  final FirebaseFunctions? _fns;
  final Future<SharedPreferences> Function() _prefs;
  static const _key = 'sm_waitlist_ids';

  Future<Set<String>> subscribed() async {
    try {
      return ((await _prefs()).getStringList(_key) ?? const []).toSet();
    } catch (_) {
      return {};
    }
  }

  /// Энг охирги [limit] та ёзилган маҳсулот, энг янгиси биринчи (рўйхат охирига қўшилади — [subscribe]). AI пуфакча
  /// хабари учун (эга 2026-12-14: «≤10»). Хато — бўш.
  Future<List<String>> recent({int limit = 10}) async {
    try {
      return smWaitlistRecent((await _prefs()).getStringList(_key), limit: limit);
    } catch (_) {
      return const [];
    }
  }

  /// Маҳсулотни ҚУРИЛМАДАГИ рўйхатдан олиб ташлайди (эга 2026-12-14: AI пуфакчадаги «Сиз кутган … яна сотувда»
  /// хабари босилгач — кейинги очилишларда қайта эълон қилинмасин). Серверга мурожаат йўқ (сервердаги навбат ўзгармайди).
  /// Рўйхатда йўқ — ёзилмайди. Хато — фақат логда.
  Future<void> remove(String productId) async {
    final id = productId.trim();
    if (id.isEmpty) return;
    try {
      final p = await _prefs();
      final ids = p.getStringList(_key);
      if (ids == null) return;
      final kept = [for (final x in ids) if (x.trim() != id) x];
      if (kept.length == ids.length) return;
      await p.setStringList(_key, kept);
    } catch (e) {
      debugPrint('[Supermarket] SM_WAITLIST_REMOVE_FAILED: $e');
    }
  }

  Future<void> subscribe(String productId) async {
    await (_fns ?? FirebaseFunctions.instance).httpsCallable('smWaitlistSubscribe').call<Object?>({'productId': productId});
    try {
      final p = await _prefs();
      final ids = (p.getStringList(_key) ?? <String>[])..remove(productId);
      // Энг кўпи 200 та (эскилари ташланади) — чексиз ўсмасин.
      ids.add(productId);
      await p.setStringList(_key, ids.length > 200 ? ids.sublist(ids.length - 200) : ids);
    } catch (_) {}
  }
}

/// Тоза функция: сақланган рўйхатдан (эскиси олдин) охирги [limit] та, энг янгиси биринчи; бўш/такрор ташланади.
List<String> smWaitlistRecent(List<String>? stored, {int limit = 10}) {
  final out = <String>[];
  for (final id in (stored ?? const <String>[]).reversed) {
    if (out.length >= limit) break;
    final t = id.trim();
    if (t.isNotEmpty && !out.contains(t)) out.add(t);
  }
  return out;
}

/// Тугаган маҳсулот учун тугма: босилса — тушунтириш (ҳозир тўлов йўқ) → тасдиқ → навбат. Ёзилган бўлса — «✓ Хабар берамиз».
class SmNotifyWhenBackButton extends StatefulWidget {
  const SmNotifyWhenBackButton({super.key, required this.productId, this.service, this.compact = false});

  final String productId;
  final SmWaitlistService? service;
  final bool compact;

  @override
  State<SmNotifyWhenBackButton> createState() => _SmNotifyWhenBackButtonState();
}

class _SmNotifyWhenBackButtonState extends State<SmNotifyWhenBackButton> {
  late final SmWaitlistService _svc = widget.service ?? SmWaitlistService();
  bool _done = false;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _svc.subscribed().then((s) {
      if (!mounted) return;
      if (s.contains(widget.productId)) {
        setState(() => _done = true);
        return;
      }
      // Йўриқнома маслаҳати (эга 2026-12-20, G1): маҳсулот сотувда йўқ — шу тугма оқими (таклиф саҳифасида; рўйхат
      // карточкаларидаги ихчам тугмада — йўқ).
      if (!widget.compact) {
        unawaited(AvaGuideHub.instance.tip(context, AvaGuideSections.supermarket, AvaGuideTriggers.smOutOfStock,
            actions: {AvaGuideActions.notify: () => unawaited(_tap())}));
      }
    });
  }

  Future<void> _tap() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(context.tr('sm_wait_title')),
        content: Text(context.tr('sm_wait_body')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(context.tr('cancel'))),
          FilledButton(key: const ValueKey('sm_wait_confirm'), onPressed: () => Navigator.pop(ctx, true), child: Text(context.tr('sm_wait_yes'))),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _busy = true);
    try {
      await _svc.subscribe(widget.productId);
      if (!mounted) return;
      setState(() => _done = true);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(context.tr('sm_wait_done'))));
    } catch (e) {
      debugPrint('[Supermarket] SM_WAITLIST_FAILED: $e');
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(context.tr('sm_wait_err'))));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.ava;
    if (_done) {
      return Row(key: ValueKey('sm_wait_done_${widget.productId}'), mainAxisSize: MainAxisSize.min, children: [
        Icon(Icons.notifications_active_outlined, size: 15, color: c.ok),
        const SizedBox(width: 4),
        Flexible(child: Text(context.tr('sm_wait_on'), style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: c.ok))),
      ]);
    }
    final button = TextButton.icon(
      key: ValueKey('sm_wait_${widget.productId}'),
      style: TextButton.styleFrom(
        visualDensity: VisualDensity.compact,
        padding: EdgeInsets.symmetric(horizontal: widget.compact ? 4 : 8),
        minimumSize: const Size(0, 30),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
      onPressed: _busy ? null : _tap,
      icon: const Icon(Icons.notifications_none_rounded, size: 16),
      label: Text(context.tr('sm_wait_btn'), style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600)),
    );
    return widget.compact ? button : AvaGuideSpot(id: AvaGuideSpots.smNotify, radius: 10, child: button);
  }
}
