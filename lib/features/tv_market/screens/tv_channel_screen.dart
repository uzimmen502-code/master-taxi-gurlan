import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/l10n/l10n_extension.dart';
import '../../../core/utils/formatters.dart';
import '../../../services/contact_reveal_service.dart';
import '../models/tv_clip.dart';
import '../repositories/tv_clips_repository.dart';
import '../repositories/tv_public_profiles_repository.dart';
import '../services/tv_clip_delete.dart';
import '../services/tv_storage_service.dart';
import '../utils/tv_highlight_order.dart';
import '../utils/tv_view_format.dart';
import '../widgets/tv_ad_label.dart';
import '../widgets/tv_channel_contact_bar.dart';
import '../widgets/tv_channel_header.dart';
import '../widgets/tv_clip_poster.dart';
import 'tv_market_feed_screen.dart';
import 'tv_publish_screen.dart';
import '../../../core/theme/ava_tokens.dart';
import '../../../core/utils/user_error.dart';

/// Doʻkonsiz nashriyotchi kanali — roliklar grid + qoʻngʻiroq.
///
/// Махфийлик 2-қисм (эга 2026-12-15, шартнома §3–4): БОШҚА эганинг канали [ownerUid] бўйича — профил
/// `tv_public_profiles_u`, клиплар `ownerUid` сўрови, обуна `tvFollow`, қўнғироқ `revealContact`. [ownerPhone] —
/// фақат ўз канали ([isOwner]) ёки uid'и ҳали йўқ эски клипдан очилганда (ўтиш даври fallback'и: клиплар телефон
/// бўйича, uid клиплардан аниқланади; аниқланмаса — обуна яширилади, қўнғироқ клип орқали очилади).
class TvChannelScreen extends StatefulWidget {
  const TvChannelScreen({
    super.key,
    this.ownerPhone = '',
    this.ownerUid = '',
    this.ownerDisplayName = '',
    this.districtLabel = '',
    this.districtId = '',
    this.highlightClipId = '',
    this.isOwner = false,
    this.clipsRepository,
    this.profilesRepository,
    this.revealService,
  });

  final String ownerPhone;
  final String ownerUid;

  /// Тест учун (бўлмаса — ҳақиқий репозиторийлар / `revealContact`).
  final TvClipsRepository? clipsRepository;
  final TvPublicProfilesRepository? profilesRepository;
  final ContactRevealService? revealService;
  final String ownerDisplayName;
  final String districtLabel;

  /// Туман номини тилга қараб кўрсатиш учун (бўш бўлиши мумкин).
  final String districtId;
  final String highlightClipId;
  final bool isOwner;

  @override
  State<TvChannelScreen> createState() => _TvChannelScreenState();
}

class _TvChannelScreenState extends State<TvChannelScreen> {
  late final _clipsRepo = widget.clipsRepository ?? TvClipsRepository();
  late final _profilesRepo = widget.profilesRepository ?? TvPublicProfilesRepository();
  // Фақат ўз канали расмини юклашда керак — эрта яратилмайди.
  late final _storage = TvStorageService();

  /// Эга uid'и: берилган ёки (эски клипдан очилганда) юкланган клиплардан аниқланган; '' — номаълум.
  String _uid = '';

  /// uid бўйича очилганми (ўз канали эмас).
  bool get _byUid => !widget.isOwner && widget.ownerUid.isNotEmpty;
  final _picker = ImagePicker();
  List<TvClip> _clips = const [];
  String _displayName = '';
  String _district = '';
  String _districtId = '';
  String _photoUrl = '';
  int _totalViewCount = 0;
  String _viewerPhone = '';
  int _followerCount = 0;
  bool _isFollowing = false;
  bool _followBusy = false;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _uid = widget.isOwner ? '' : widget.ownerUid.trim();
    _displayName = tvOwnerDisplayName(widget.ownerDisplayName);
    _district = widget.districtLabel.trim();
    _districtId = widget.districtId.trim();
    _load();
  }

  Future<void> _load() async {
    try {
      // T7 (эга 2026-12-07): профиль ҳужжати БИР марта ўқилади (аввал исм, жами кўриш, расм ва
      // обуначилар учун 3–4 марта) ва клиплар билан ПАРАЛЛЕЛ.
      final profileF = _byUid
          ? _profilesRepo.fetchProfileByUid(widget.ownerUid, shopNameFallback: _displayName.isEmpty)
          : _profilesRepo.fetchProfile(
              widget.ownerPhone,
              shopNameFallback: _displayName.isEmpty,
            );
      final list = _byUid
          ? await _clipsRepo.fetchByOwnerUid(widget.ownerUid)
          : await _clipsRepo.fetchByOwner(widget.ownerPhone);
      // Эски клипдан (uid'сиз) очилган: uid шу эганинг клипларидан (сервер ёзган `ownerUid`) — обуна ва қўнғироқ учун.
      if (_uid.isEmpty && !widget.isOwner) {
        for (final c in list) {
          if (c.ownerUid.isNotEmpty) {
            _uid = c.ownerUid;
            break;
          }
        }
      }
      // K1: кўришлар сони — клип + `tv_clip_stats` дельтаси.
      // Эга 2026-12-08: СМ таклифи видеоси админ рухсатисиз очиқ каналда ҳам кўринмайди ([TvClip.feedHeld]).
      final active = await _clipsRepo.withStats(list.where((c) => c.isActive && !c.feedHeld).toList());
      final sorted = tvOrderHighlightFirst(
        active,
        (c) => c.id == widget.highlightClipId,
      );
      final profile = await profileF;
      if (_displayName.isEmpty) {
        _displayName = tvOwnerDisplayName(profile.name);
      }
      if (_district.isEmpty && sorted.isNotEmpty) {
        _district = sorted.first.districtLabel.trim();
        _districtId = sorted.first.districtId.trim();
      }
      var viewerPhone = '';
      var isFollowing = false;
      var followerCount = profile.followerCount;
      if (!widget.isOwner) {
        final prefs = await SharedPreferences.getInstance();
        viewerPhone = phoneDigits(prefs.getString('user_phone') ?? '');
        if (viewerPhone.isNotEmpty && _uid.isNotEmpty) {
          // Обуна ҳолати — `tvFollow` (шартнома §4.2); хато — обуна йўқ деб кўрсатилади (тугма ишлайверади).
          try {
            final st = await _profilesRepo.follow(_uid, op: 'get');
            isFollowing = st.following;
            followerCount = st.followerCount;
          } catch (e) {
            debugPrint('[TvChannel] follow get: $e');
          }
        }
      }
      if (!mounted) return;
      setState(() {
        _clips = sorted;
        _totalViewCount = profile.totalViewCount;
        _photoUrl = profile.photoUrl;
        _followerCount = followerCount;
        _viewerPhone = viewerPhone;
        _isFollowing = isFollowing;
        _loading = false;
      });
    } catch (e) {
      debugPrint('[TvChannel] $e');
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _toggleFollow() async {
    if (_followBusy) return;
    if (_viewerPhone.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(context.tr('tv_channel_follow_need_auth'))),
      );
      return;
    }
    _followBusy = true;
    final was = _isFollowing;
    setState(() {
      _isFollowing = !was;
      _followerCount += was ? -1 : 1;
    });
    try {
      final st = await _profilesRepo.follow(_uid, op: was ? 'unfollow' : 'follow');
      if (mounted) {
        setState(() {
          _isFollowing = st.following;
          _followerCount = st.followerCount;
        });
      }
    } catch (e) {
      debugPrint('[TvChannel] follow $e');
      if (mounted) {
        setState(() {
          _isFollowing = was;
          _followerCount += was ? 1 : -1;
        });
        if (e is TvFollowException && e.needsLogin) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(context.tr('tv_channel_follow_need_auth'))),
          );
        }
      }
    } finally {
      _followBusy = false;
    }
  }

  Future<void> _pickPhoto() async {
    final picked = await _picker.pickImage(source: ImageSource.gallery, imageQuality: 88);
    if (picked == null) return;
    try {
      var bytes = await picked.readAsBytes();
      bytes = await _storage.compressShopPhoto(bytes);
      final url = await _storage.uploadProfilePhoto(
        ownerPhone: widget.ownerPhone,
        bytes: bytes,
      );
      await _profilesRepo.upsertPhoto(uid: widget.ownerPhone, photoUrl: url);
      if (!mounted) return;
      setState(() => _photoUrl = url);
    } catch (e) {
      debugPrint('[TvChannel] photo $e');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(userErrorMessage(context, e, fallbackKey: 'err_photo_upload'))));
      }
    }
  }

  /// Қўнғироқ — фақат `revealContact` (шартнома §4.1): uid маълум — `channel`; uid ҳали йўқ эски канал — шу
  /// эганинг клипи орқали (`clip`). Иккаласи ҳам йўқ — тугма кўрсатилмайди ([_callTarget] `null`).
  ({String kind, String id})? get _callTarget {
    if (_uid.isNotEmpty) return (kind: ContactRevealKind.channel, id: _uid);
    final clipId = widget.highlightClipId.isNotEmpty ? widget.highlightClipId : (_clips.isEmpty ? '' : _clips.first.id);
    return clipId.isEmpty ? null : (kind: ContactRevealKind.clip, id: clipId);
  }

  Future<void> _call() async {
    final t = _callTarget;
    if (t == null) return;
    await revealAndCall(context, kind: t.kind, id: t.id, service: widget.revealService);
  }

  Future<void> _openClip(TvClip clip) async {
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => TvMarketFeedScreen(initialClip: clip),
      ),
    );
  }

  Future<void> _publish() async {
    final ok = await Navigator.push<bool>(
      context,
      MaterialPageRoute(builder: (_) => const TvPublishScreen()),
    );
    if (ok == true && mounted) await _load();
  }

  Future<void> _edit(TvClip clip) async {
    final updated = await Navigator.push<TvClip>(
      context,
      MaterialPageRoute(builder: (_) => TvPublishScreen(editClip: clip)),
    );
    if (updated != null && mounted) await _load();
  }

  Future<void> _delete(TvClip clip) async {
    final ok = await confirmDeleteTvClip(context, clip);
    if (ok && mounted) await _load();
  }

  String get _title {
    if (_displayName.isNotEmpty) return _displayName;
    return context.tr('tv_channel_title');
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF6F7F9),
      appBar: AppBar(
        leading: const BackButton(color: Colors.black87),
        title: Text(_title),
        backgroundColor: Colors.white,
        foregroundColor: Colors.black87,
        iconTheme: const IconThemeData(color: Colors.black87),
        actionsIconTheme: const IconThemeData(color: Colors.black87),
        elevation: 0.4,
      ),
      floatingActionButton: widget.isOwner
          ? FloatingActionButton.extended(
              onPressed: _publish,
              backgroundColor: AvaLight.ok,
              foregroundColor: Colors.black,
              icon: const Icon(Icons.videocam_rounded),
              label: Text(
                context.tr('tv_channel_publish'),
                style: const TextStyle(fontWeight: FontWeight.w800),
              ),
            )
          : null,
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _clips.isEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(28),
                    child: Text(
                      context.tr('tv_market_no_clips'),
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: Colors.grey.shade600,
                        fontWeight: FontWeight.w600,
                        fontSize: 15,
                      ),
                    ),
                  ),
                )
              : CustomScrollView(
                  slivers: [
                    SliverPadding(
                      padding: const EdgeInsets.fromLTRB(14, 14, 14, 0),
                      sliver: SliverToBoxAdapter(
                        child: TvChannelHeader(
                          displayName: _displayName,
                          districtLabel: _district,
                          districtId: _districtId,
                          clipCount: _clips.length,
                          totalViewCount: _totalViewCount,
                          photoUrl: _photoUrl,
                          onEditPhoto: widget.isOwner ? _pickPhoto : null,
                          followerCount: _followerCount,
                          isFollowing: _isFollowing,
                          // Эга uid'и номаълум (эски, backfill'сиз канал) — обуна тугмаси йўқ (`tvFollow` uid талаб қилади).
                          onToggleFollow: widget.isOwner || _uid.isEmpty ? null : _toggleFollow,
                        ),
                      ),
                    ),
                    SliverPadding(
                      padding: const EdgeInsets.fromLTRB(14, 0, 14, 96),
                      sliver: SliverToBoxAdapter(
                        child: Text(
                          context.tr('tv_channel_clips'),
                          style: const TextStyle(
                            fontWeight: FontWeight.w800,
                            fontSize: 15,
                          ),
                        ),
                      ),
                    ),
                    SliverPadding(
                      padding: const EdgeInsets.fromLTRB(12, 8, 12, 96),
                      sliver: SliverGrid(
                        gridDelegate:
                            const SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: 2,
                          mainAxisSpacing: 10,
                          crossAxisSpacing: 10,
                          childAspectRatio: 0.72,
                        ),
                        delegate: SliverChildBuilderDelegate(
                          (context, i) {
                            final clip = _clips[i];
                            final hi = clip.id == widget.highlightClipId;
                            return _ClipTile(
                              clip: clip,
                              highlight: hi,
                              showOwnerMenu: widget.isOwner,
                              onTap: () => _openClip(clip),
                              onEdit: () => _edit(clip),
                              onDelete: () => _delete(clip),
                            );
                          },
                          childCount: _clips.length,
                        ),
                      ),
                    ),
                  ],
                ),
      bottomNavigationBar:
          widget.isOwner || _callTarget == null ? null : TvChannelContactBar(onCall: _call),
    );
  }
}

class _ClipTile extends StatelessWidget {
  const _ClipTile({
    required this.clip,
    required this.highlight,
    required this.showOwnerMenu,
    required this.onTap,
    required this.onEdit,
    required this.onDelete,
  });

  final TvClip clip;
  final bool highlight;
  final bool showOwnerMenu;
  final VoidCallback onTap;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.white,
      borderRadius: BorderRadius.circular(14),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Container(
          decoration: BoxDecoration(
            border: Border.all(
              color: highlight
                  ? AvaLight.ok
                  : Colors.grey.shade200,
              width: highlight ? 2 : 1,
            ),
            borderRadius: BorderRadius.circular(14),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    TvClipPoster(url: clip.posterUrl),
                    if (clip.isAd)
                      Positioned(
                        left: 6,
                        bottom: 6,
                        child: TvAdLabel(clip: clip, compact: true),
                      ),
                    if (highlight)
                      Positioned(
                        top: 6,
                        left: 6,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 7,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: AvaLight.ok,
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(
                            context.tr('tv_channel_from_reel'),
                            style: const TextStyle(
                              color: Colors.black,
                              fontWeight: FontWeight.w800,
                              fontSize: 9,
                            ),
                          ),
                        ),
                      ),
                    if (showOwnerMenu)
                      Positioned(
                        top: 4,
                        right: 4,
                        child: Material(
                          color: Colors.black54,
                          shape: const CircleBorder(),
                          child: PopupMenuButton<String>(
                            padding: EdgeInsets.zero,
                            icon: const Icon(
                              Icons.more_vert,
                              color: Colors.white,
                              size: 20,
                            ),
                            onSelected: (v) {
                              if (v == 'edit') onEdit();
                              if (v == 'delete') onDelete();
                            },
                            itemBuilder: (ctx) => [
                              PopupMenuItem(
                                value: 'edit',
                                child: Text(ctx.tr('tv_market_edit')),
                              ),
                              PopupMenuItem(
                                value: 'delete',
                                child: Text(ctx.tr('tv_market_delete')),
                              ),
                            ],
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(8, 8, 8, 10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      clip.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: 13,
                      ),
                    ),
                    if (clip.hasPrice)
                      Text(
                        formatMoney(clip.price),
                        style: const TextStyle(
                          color: AvaLight.ok,
                          fontWeight: FontWeight.w800,
                          fontSize: 13,
                        ),
                      ),
                    if (clip.viewCount > 0)
                      Row(
                        children: [
                          Icon(Icons.visibility_outlined,
                              size: 12, color: Colors.grey.shade600),
                          const SizedBox(width: 3),
                          Text(
                            tvFormatViewCount(clip.viewCount),
                            style: TextStyle(
                              color: Colors.grey.shade600,
                              fontWeight: FontWeight.w700,
                              fontSize: 11,
                            ),
                          ),
                        ],
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
