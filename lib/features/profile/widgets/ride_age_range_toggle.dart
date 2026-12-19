import 'dart:async';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/l10n/l10n_extension.dart';
import '../../../core/theme/ava_tokens.dart';
import '../../../core/utils/formatters.dart';
import '../../../repositories/ride_age_repository.dart';

/// Профил → «Ёш оралиғим шаҳарлараро сафарда кўринсин» (`users/{uid}.showAgeRange`, эга 2026-12-19).
/// Майдон йўқ — ЎЧИҚ (кўрсатилмайди). Ўзгарганда ҳайдовчининг ўз рейсидаги `driverAgeRange` ҳам мослашади
/// (ёқилса оралиқ, ўчирилса дарҳол ўчади). Йўловчи бронлари — кейинги бронда (сервер бронь пайтида ўқийди).
class RideAgeRangeStore {
  RideAgeRangeStore({RideAgeRepository? repo}) : _repo = repo ?? RideAgeRepository();

  final RideAgeRepository _repo;

  Future<String> _uid() async {
    final prefs = await SharedPreferences.getInstance();
    return canonicalPhoneId(prefs.getString('user_phone') ?? '');
  }

  Future<bool> load() async {
    final uid = await _uid();
    if (uid.length < 12) return false;
    final p = await _repo.loadProfile(uid);
    return p?.consent == true;
  }

  Future<void> save(bool on) async {
    final uid = await _uid();
    if (uid.length < 12) throw StateError('RIDE_AGE_NO_USER');
    await _repo.saveConsent(uid, on);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(RideAgeRepository.prefsKey(uid), on ? 'yes' : 'no');
    unawaited(_repo.syncDriverRide(uid).catchError((Object e) {
      debugPrint('[Profile] RIDE_AGE_DRIVER_SYNC_FAILED: $e');
    }));
  }
}

class RideAgeRangeToggle extends StatefulWidget {
  const RideAgeRangeToggle({super.key, this.load, this.save});

  final Future<bool> Function()? load;
  final Future<void> Function(bool on)? save;

  @override
  State<RideAgeRangeToggle> createState() => _RideAgeRangeToggleState();
}

class _RideAgeRangeToggleState extends State<RideAgeRangeToggle> {
  RideAgeRangeStore? _store;
  RideAgeRangeStore get _s => _store ??= RideAgeRangeStore();
  bool? _on;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    () async {
      try {
        final v = await (widget.load ?? _s.load)();
        if (mounted) setState(() => _on = v);
      } catch (e) {
        debugPrint('[Profile] RIDE_AGE_LOAD_FAILED: $e');
        if (mounted) setState(() => _on = false);
      }
    }();
  }

  Future<void> _set(bool v) async {
    final prev = _on;
    setState(() {
      _on = v;
      _saving = true;
    });
    try {
      await (widget.save ?? _s.save)(v);
    } catch (e) {
      debugPrint('[Profile] RIDE_AGE_SAVE_FAILED: $e');
      if (!mounted) return;
      setState(() => _on = prev);
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(context.tr('ride_age_save_failed'))));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.ava;
    return SwitchListTile(
      key: const ValueKey('ride_age_range_toggle'),
      secondary: Icon(Icons.person_outline, color: c.ink2),
      value: _on ?? false,
      onChanged: _on == null || _saving ? null : _set,
      title: Text(context.tr('ride_age_toggle_title'), style: TextStyle(fontSize: 16, color: c.ink)),
      subtitle: Text(context.tr('ride_age_toggle_hint'), style: TextStyle(fontSize: 14, color: c.ink2)),
    );
  }
}
