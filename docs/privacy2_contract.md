# Privacy wave part 2 — server ↔ app contract (v1, 2026-12-15)

Owner approved the wave («ҳа», 2026-12-15, stage B). This file is binding for the server agent (`feat/privacy2-srv`,
rules in `rules-liked`) and the app agent (S6). Legend: **CONFIRMED** (code, file:line), **INFERRED**, **PROPOSED**
(owner decision pending — implemented as config with a marked default), **UNKNOWN**.
Line numbers: server = `functions/` @ `9d8b36d9`; app = `lib/` @ `feat/wave2-base 86fe17e3`; rules = `rules-liked @5df55b9e`.

Golden rule for the transition: **old APKs (≤147) keep working unchanged** (dual-accept / dual-write). New APK (148+)
must not need any other person's phone except through `revealContact`. Nothing is removed until the cutoff (S7, later).

---

## 1. Public owner key = `ownerUid` (Firebase Auth uid)

- `ownerUid` = the uid of the Firebase Auth user whose `phoneNumber` is the owner's phone. It is the same value the app
  has in `FirebaseAuth.instance.currentUser.uid` after a phone login: the server signs custom tokens for
  `getUserByPhoneNumber('+998…').uid` (CONFIRMED `index.js:828-846, 860-877`); feed v2 already publishes it
  (CONFIRMED `tv_feed_build.js:168-188`, `tv_feed.js:399-411`; app `tv_clip_owner.dart:12-18`). SMS sign-in lands on
  the same Auth user (INFERRED: Firebase keeps one user per phone number).
- Anonymous sessions have a uid but no `phone_number` claim → they are never owners and cannot reveal/comment/follow.
- Rules compare `request.auth.uid == resource.data.ownerUid` (no lookup).
- **Server mapping phone → uid**: field `users/{phone12}.authUid` (server-only; rules forbid client create/update of it).
  Written on every successful login token (`createPhoneCustomToken`, only when missing/different, only if the users doc
  exists) and lazily by `owner_uid.js` (fallback `auth.getUserByPhoneNumber`, never creates Auth users).
  **uid → phone**: server only, `auth.getUser(uid).phoneNumber`. The app never gets a mapping.
- **Phone-change caveat**: a new phone = a new Auth user = a new uid (`index.js:832-836`). Content created under the old
  phone keeps the old `ownerUid`, exactly as phone-keyed content keeps the old phone today. Account deletion deletes the
  Auth user → old `ownerUid` values dangle (treated as "owner not found").

## 2. New / changed fields on existing public docs

| Doc | Field | Who writes | Notes |
|---|---|---|---|
| `tv_clips/{id}` | `ownerUid` | **New APK on create** (rules: must equal `request.auth.uid`); server stamps it on create if missing (old APKs; `onTvClipSocialPublish`); backfill tool for existing | Owner can never change it afterwards. `ownerPhone` stays until cutoff. |
| `tv_shop_items/{id}` | `ownerUid` | Same: new APK on create; server stamps on create (`onShopItemModeration`); backfill | Same lock. |
| `tv_clips/{id}/comments/{cid}` | `authorUid` | **New APK on create** | New APK writes `authorUid` and **does not write `authorPhone`**. Old comments get `authorUid` from the backfill tool (re-run before cutoff for comments written by old APKs meanwhile — no trigger on comments, to save cost). |
| `search_index/{shop_item_*}` | `target.ownerUid` | server (existing trigger) | Copied from the item's `ownerUid` when present. |
| `search_index/{shop_*}` | `target.ownerUid` | server (existing trigger) | Looked up from `users/{phone}.authUid`. |

Comment rules (dual): create allowed if `authorPhone` matches the token phone (old) **or** (`authorUid == request.auth.uid`
and the session has a phone claim and no foreign `authorPhone`). Delete: author by phone **or** by uid, or admin.
App "is mine": `c.authorUid == me.uid`; while `authorUid` is empty (old comment not yet backfilled) fall back to the
old phone-tail check. The fallback is removed at cutoff.

## 3. uid-keyed public mirrors (server-maintained, no PII)

Written only by server triggers on the phone-keyed source docs (single source of truth stays the phone-keyed doc during
the transition). Rules: `get` everyone, `list` admin only, client write never. Missing doc = no profile/shop.

### `tv_public_profiles_u/{ownerUid}` ← `tv_public_profiles/{phone}`
`name` (string, phone-like text removed → ''), `photoUrl` (only if the URL has no phone in its path, else ''),
`totalViewCount` (int), `followerCount` (int), `updatedAt`.
### `tv_shops_u/{ownerUid}` ← `tv_shops/{phone}`
`name`, `status` ('active'|'blocked'), `publicId` (share link id, '' if none), `areaLat`, `areaLng` (approximate, only if
present), `showExactLocation` (bool), `createdAt`, `updatedAt`. Never: `ownerPhone`, `blocked*` actor/reason, pickup.

App reads that switch (new APK):
| Today (phone) | New APK |
|---|---|
| `tv_public_profiles/{phone}` get (`tv_public_profiles_repository.dart:92,108,159,177,214,254`) | `tv_public_profiles_u/{ownerUid}` get |
| `tv_shops/{phone}` get (`tv_public_profiles_repository.dart:96,111,186`, `tv_shop_repository.dart:31,46,56`, `home_banner_sources.dart:46`) | `tv_shops_u/{ownerUid}` get |
| `tv_clips where ownerPhone == … orderBy createdAt desc` (`tv_clips_repository.dart:616`) | `tv_clips where ownerUid == … orderBy createdAt desc` (**new index**, §8) |
| `tv_shop_items where ownerPhone == …` (`tv_shop_repository.dart:196,206,222`) | `tv_shop_items where ownerUid == …` (orderBy createdAt: **new index**; count with status: no composite needed) |
| follow toggle/get via `followers/{phone}` (`tv_public_profiles_repository.dart:194-247`) | callable `tvFollow` (§4.2) |
| call buttons with `ownerPhone`/`item.ownerPhone` (`tv_channel_screen.dart:182`, `tv_market_feed_screen.dart:1080`, `tv_shop_item_detail_screen.dart:142`, `tv_shop_public_screen.dart:355`, `tv_vitrine_card.dart:45`, `ad_card.dart:79`, `ad_details_screen.dart:173`) | callable `revealContact` (§4.1) |
| `TvClipOwnerResolver` reading `tv_clips/{id}.ownerPhone` (`tv_clip_owner.dart:42-61`) | not needed: use `ownerUid` for ownership, `revealContact` for calls |

Own content (my channel / my shop / my items) may keep using the caller's own phone (it is the caller's own data).
Writes of the owner's own `tv_public_profiles/{myPhone}` / `tv_shops/{myPhone}` stay as today until cutoff.

## 4. Callables

All errors are `HttpsError(status, message, details)` with `details.code` (diagnostic) and, for user-facing ones,
`details.messages = {uz_Cyrl, uz_Latn, ru}`. Region: default (us-central1), like the existing callables.

### 4.1 `revealContact` (new)
Request `{kind: 'clip'|'shop_item'|'shop'|'channel'|'ad', id: string}`; `id` = doc id for clip/shop_item/ad, `ownerUid`
for shop/channel.
Response `{ok: true, phone: '998901234567', own: bool, free: bool, used: int, limit: int}` (`phone` = 12 digits; call
with the existing `callPhone`). `own` = caller's own target (never counted); `free` = already revealed by this caller
within 24 h (not counted).
Target rules:
- `clip`: `status == 'active'`, not expired (`expiresAt` absent or future), `showPhone != false` → `ownerPhone`.
- `shop_item`: `status == 'active'` → `ownerPhone`.
- `shop`: `tv_shops/{phone}` exists and `status != 'blocked'` → phone.
- `channel` (**PROPOSED** policy, owner may change): owner has ≥1 active clip with `showPhone != false` among the
  latest 20 active → phone.
- `ad`: `status == 'active'` → `phone` (≥9 digits) else `ownerId` else `authorPhone` (same order as
  `ad_details_screen.dart:156-160` / `ad_card.dart:72-79`).
Limit: per caller per Tashkent day, `settings/privacy.revealDailyLimit` (int 1..1000; **default 50 — CONFIRMED by the
owner 2026-12-18 «чекловни 50 тага ўзгартир»; before: 30, owner 2026-12-15 «ок»**). Transaction on `contact_reveal_limits/{callerUid}_{yyyy-mm-dd}` + mark
`contact_reveal_marks/{sha256(callerUid|kind|id)[:32]}` (24 h). Repeat within 24 h = free, no write (CONFIRMED).
Audit: every counted reveal → `contact_reveals/{auto}` `{kind, targetId, callerUid, callerTail '***1234', ownerTail,
day, at, expireAt(+180 d)}` — admin-only read, no client write; logs carry tails only.
Errors (`status` / `details.code`): `unauthenticated`/`UNAUTHENTICATED`; `unauthenticated`/`PHONE_LOGIN_REQUIRED`
(anonymous); `invalid-argument`/`INVALID_REQUEST`; `not-found`/`TARGET_NOT_FOUND`; `failed-precondition`/
`TARGET_INACTIVE`; `failed-precondition`/`CONTACT_HIDDEN`; `resource-exhausted`/`REVEAL_LIMIT` (`details.limit`,
`details.resetAtMs`).

### 4.2 `tvFollow` (new)
Request `{ownerUid, op: 'get'|'follow'|'unfollow'}` → `{ok: true, following: bool, followerCount: int}`.
Phone login required. Writes the SAME docs old APKs write (`tv_public_profiles/{ownerPhone}/followers/{callerPhone}` +
`followerCount ±1` when the profile doc exists) in one transaction; repeating an op is a no-op (idempotent).
Errors: `UNAUTHENTICATED`, `PHONE_LOGIN_REQUIRED`, `INVALID_REQUEST`, `not-found`/`OWNER_NOT_FOUND`,
`failed-precondition`/`SELF_FOLLOW`.

### 4.3 `resolveShopLink` (changed, still no login)
Response adds `ownerUid` (string, '' if unknown) for shop/business links. `ownerPhone` and `businessId` stay for old
APKs **until cutoff**; new APK must not use `ownerPhone`. `businessId` still contains the owner phone
(`<phone>_<req>`, `business_directory.js:559`) — re-key is S8 (not now). Restaurant branch unchanged.

### 4.4 `getRestaurantsAccess` (extended, reused — `restaurant_orders.js:711`)
Request `{features: true}` → adds `bookings: bool` and `sections: string[]` (visible section keys for the caller,
computed server-side from `settings/restaurant_bookings`, `settings/restaurant_sections` and the private tester list).
Without `features` the response is unchanged `{allowed, stage}` (old APKs). New APK: read the public settings docs for
stage/thresholds as today, but never use their `testerIds`; when a stage is `internal`, ask `getRestaurantsAccess
({features: true})` (phone login) — guests see only `public` stages.
Other module gates (`module_config/*` `testerIds`): use existing access callables where they exist
(`getRestaurantsAccess`, `getBusinessOrdersAccess`, `getChinaInquiryAccess`, `getProductVideoAccess`,
`getSupermarketAccess`, demand `getLogisticsAccess`); wholesale-orders / customer-confirm gates have no access callable
(UNKNOWN/PROPOSED, `functions_demand`, out of this wave).

### 4.5 `getMyActorAlias` (new, admin roles only) — S2
`{}` → `{ok: true, alias: 'adm_0123456789ab'}`. Admin web must write this alias instead of its phone into client-written
actor fields (`moderatedBy` in `wholesale_products_repository.dart:386,401`, `jobs_repository.dart:328,344`;
`approvedBy` `wholesale_sellers_repository.dart:188,202`; `updatedBy` `anomaly_settings_screen.dart:94`,
`oil_change_repository.dart:237`, `splash_settings.dart:45`).

## 5. S2 — admin actor alias
`users/{adminPhone}.actorAlias` = `'adm_' + 12 random hex`, created once in a transaction (same pattern as
`realtyOwnerKey`, `realty.js:210-228`), server-only field. Server write sites of `moderatedBy/approvedBy/blockedBy/
updatedBy/lastEditedBy/hiddenBy` on public/listed docs now store the alias (values `'auto'`, `'system…'` unchanged).
`admin_audit` keeps the real phone (admin-only). Backfill tool replaces phone-shaped values in those fields.
App impact: admin screens that display these fields show `adm_…` instead of a phone; nothing parses them.

## 6. S3 — restaurant tester lists
Real lists move to `server_config/restaurant_testers` `{sections: [phone12], bookings: [phone12], updatedAt}` (no rules
match = closed). The public `settings/restaurant_sections.testerIds` / `settings/restaurant_bookings.testerIds` are now
written as `[]` unless that doc has a stage `internal` (old APKs need the list only for `internal`:
`bookings.dart:53-57`, `restaurant_sections.dart:105-116`). Server checks read the private doc (fallback: public field).
PROPOSED at cutoff: never publish `testerIds`.

## 7. S4 — tutors opaque id
`tutor_profiles/{phone}.cardId` = `'tc_' + 24 random hex` (server, once). Server writes BOTH: old
`tutor_cards/{phone}` + `tutor_contacts/{phone}` (old APKs) and new `tutor_cards_v2/{cardId}` + `tutor_contacts_v2/{cardId}`.
v2 card = same fields as v1 (`tutors.js:343-356`) but `tutorId = cardId`. Rules for v2 = v1 (cards public read;
contacts `get` with phone login; no writes). `tutorTrack({kind, tutorId})` accepts a phone (old) or a `tc_…` id (new).
New APK: list/read `tutor_cards_v2`, contacts `tutor_contacts_v2/{card.tutorId}`, track with `card.tutorId`.
Remaining leak (not S4): tutor `photoUrl` storage paths may contain the phone (media wave S1).

## 7b. Media (rules only; tool = feat/privacy2-media)
- Storage `tv_shop_u/{uid}/{file}`: same rule as `tv_profile_u` (owner uid + phone token, `image/*` < 8 MB, get public,
  no list). New APK uploads shop/vitrine photos there (when `settings/app.tvMediaUidPaths` is on).
- `tv_shop_items.mediaRelocatedAt` is server-only (in `tvShopModerationKeys`).

## 8. Indexes needed (new APK queries) — added to deploy list, not to this branch
- `tv_clips`: `ownerUid ASC, createdAt DESC`
- `tv_shop_items`: `ownerUid ASC, createdAt DESC`

## 9. Settings `settings/privacy` (public-readable config, admin writes) and owner decisions (2026-12-15)
- `revealDailyLimit` int — default **50** (CONFIRMED, owner 2026-12-18 «чекловни 50 тага ўзгартир»; before: 30, 2026-12-15).
  What: fallback when the key is absent/invalid. Why: owner decision. Impact: callers without the key in
  `settings/privacy` get 50 new reveals per Tashkent day; an explicit admin value (1..1000) still wins. Server-only change
  (`functions/privacy_contact.js` `DEFAULT_DAILY_LIMIT`); production only after deploy of `revealContact` (stage C).
- `marshrutPushNoPhone` bool — default **TRUE** (CONFIRMED, owner «ҳа»): `onMarshrutTripCreate` push has no passenger
  phone in the body and `data.userPhone = ''`. Only an explicit `false` restores the old text (kill-switch). No app build
  reads `data.userPhone` for `marshrut_request` (`push_navigation.dart:442-465` routes by `tripId`; `enrichFcmData`
  only sets `screen`; checked lineages c071d247 → 484dd83b → 86fe17e3). The driver still sees/calls the passenger from
  the trip doc (`trips/{id}.userPhone`, `ride_request_card.dart:46`, `driver_panel_marshrut_screen.dart:328-350`) —
  unchanged, so acceptance and the call button keep working; only the tray/lock-screen text loses the number.
- `/clip/**` (`clipPage`) and `/s/**` (`shopPage`) pages (CONFIRMED, owner «ҳа»): images/videos come only from doc fields;
  a phone-free (`tv_clips_u`/`tv_profile_u`/`tv_shop_u`) URL is preferred, an old phone-path URL is still shown until
  migrated (no stripping); the HTML adds no phone anywhere (meta, links). User-typed titles are not filtered (owner).

## 10. Old APKs now vs. cutoff (S7 — not now, owner timing)
Old APKs keep: `ownerPhone`/`authorPhone` fields, phone-keyed `tv_public_profiles`/`tv_shops`/followers/likes, feed v1,
`resolveShopLink.ownerPhone`, `tutor_cards/{phone}`, public `testerIds` while a stage is `internal`, phone-based rules
branches. At cutoff (after `config/app_version.minSupportedBuild` ≥ 148 and 24–48 h): move `ownerPhone`/`authorPhone`
to server-only private docs, stop feed v1, drop `ownerPhone` from `resolveShopLink`, stop/delete v1 tutor docs and
public tester lists, remove the rules' phone branches, re-key followers/likes. Until cutoff the phone data stays public
for everyone, whatever APK they use.
