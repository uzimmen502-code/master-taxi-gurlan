# AVA AI agent — contract v1 (server ↔ app)

Owner decisions 2026-12-15: С1–С10 and Қ1–Қ24 accepted as proposed; С8 = all app-side AI parts ship in APK 148.
Proposal: https://claude.ai/artifact/RMLfT3vLnE6RS174Y5ZAAo. This file is the single contract both sides implement.
Code copies: server `functions/ava_ai/contract.js`, app `lib/features/assistant/agent/ava_ai_contract.dart`.
Any change to ids or field names = change all three files in the same merge.

## 0. Principle (non-negotiable)

AI proposes → user taps → the APP calls an EXISTING callable/flow with the user's own token.
The server agent loop NEVER calls an order/money/cancel callable itself and NEVER writes on the user's behalf.
Prices shown on cards come only from server data/quotes, never from the model. Integers in UZS.

## 1. Request / response

`assistantChat` request (existing `{text, conversationId?}`) gains OPTIONAL fields; old APKs send none:

| field | type | meaning |
|---|---|---|
| `cardsVersion` | int | app understands cards of this version (APK 148 sends `1`). Server emits cards ONLY when ≥1; otherwise text-only, exactly like today |
| `context.module` | string | module id of the screen the user came from (`kKnownModuleIds`), optional |
| `context.subject` | string ≤80 | screen subject (e.g. SM group id), optional |
| `context.activeDistrictId` | string | top-bar active district (server re-validates; used for module gate) |
| `lang` | `uz_Cyrl` \| `uz_Latn` \| `ru` | language for card texts; default `uz_Cyrl` |

Response gains `cards: Card[]` (only when `cardsVersion ≥ 1`). The same array is stored on the assistant message doc as `cards` and `cardsVersion: 1`. The `reply` text must always make sense on its own (old APKs).

`assistantGetStatus` response gains `agent: { enabled: bool, stage: 'off'|'internal'|'pilot'|'public' }` — enabled for THIS user (stage + tester list + pilot district). App shows tool-dependent quick questions (Қ3) only when `agent.enabled`.

New callable `assistantCardResult` (us-central1, phone-token auth like other assistant callables):
`{ conversationId, messageId, cardId, rowId?, result: 'done'|'failed'|'cancelled', refId?, errorCode? }` → `{ ok, state }`.
Server: transaction on `users/{uid}/assistant_conversations/{c}/assistant_messages/{m}`; only own docs; transitions `new → done|failed|cancelled`, `failed → done` and `cancelled → done` allowed (user can back out of a prefill checkout and finish later), `done` is final; repeat = no-op (idempotent). `refId` ≤64 chars [A-Za-z0-9_-]. Stored in `cards[i].state` / `rows[j].state` + `cards[i].refId`.

## 2. Card

```json
{
  "id": "c1",                       // unique in message, [a-z0-9_]{1,24}
  "type": "open|compare|confirm|status|plan",
  "module": "intercity",            // kKnownModuleIds; app re-checks the gate
  "title": "Гурлан → Тошкент",      // server text, in `lang`
  "subtitle": "…", "note": "…",     // optional
  "lines": [ { "label": "Етказиш", "value": "8 000", "amount": 8000 } ],   // optional
  "total": { "amount": 120000, "currency": "UZS" },                        // optional
  "target": { "id": "intercity.search", "params": { "from": "Гурлан", "to": "Тошкент" } },
  "action": { "id": "sm.checkout", "payload": { … }, "idemKey": "srv-generated", "expected": { "amount": 120000 } },
  "rows": [ Row ],                   // compare / status / plan
  "expiresAt": 1765800000000,        // ms; app disables buttons after it
  "state": "new"                     // new|done|failed|cancelled — server-updated
}
```
Row: `{ id, title, subtitle?, value?, amount?, badge?: 'best'|'ok'|'warn'|'info'|'gray', target?, action?, state? }`.

Button labels are APP l10n (3 languages): open → «Очиш», confirm → «Тасдиқлайман», prefill → «Кўриш ва тасдиқлаш», status row → «Очиш», plan step → per its target/action.
Unknown `type`, `target.id` or `action.id` → the app hides that card/row (never crashes). Server validates every card before saving (§5).

## 3. Targets (navigation, level L2) — app `AvaNavigator.open(context, target)`

Own-order targets (`order.*`) skip the module gate, like push navigation (merge 2026-12-15). All other targets re-check: module gate for the active district, phone (`needPhoneForAction`), tester/stage access where the module has it. A target never creates anything.

| target id | params | app opener (verified 12-15, wave2-base e481760a) | module |
|---|---|---|---|
| `intercity.search` | from?, to? | `IntercityTaxiScreen(autoFrom, autoTo)` | intercity |
| `local_taxi.home` | — | `LocalTaxiScreen()` (NOT `SearchingScreen`) | local_taxi |
| `marshrut.home` | — | `MarshrutTaxiScreen()` (NOT waiting screen) | marshrut |
| `yuk_local.home` | listingId? | `YukLocalScreen(highlightListingId)` | yuk_local |
| `yuk_intercity.home` | listingId?, from?, to? | `YukIntercityScreen(...)` | yuk_intercity |
| `supermarket.home` | groupId?, weeklyListId? | `openSupermarketWith(nav, …)` | supermarket |
| `supermarket.group` | groupId | `openSmGroupDirect(nav, groupId:)` | supermarket |
| `supermarket.basket` | listId? | `openSmBasket(nav, openListId:)` | supermarket |
| `food_city.home` | — | `openFoodCity(nav)` | supermarket |
| `holiday.basket` | occasionId? | `openHolidayBasket(nav, occasionId:)` | supermarket |
| `market.home` | marketId, category? | `openMarket(ctx, marketId, initialCategory:)` | taxonomy module |
| `wholesale.home` | — | `WholesaleMarketScreen(userPhone:)` | wholesale_market |
| `restaurants.list` | — | `RestaurantsListScreen(...)` | restaurants |
| `restaurant.page` | restaurantId, itemId? | `openRestaurantChecked(ctx, id, source:'ai')` (+focus item if supported) | restaurants |
| `realty.home` | — | `RealtyScreen()` (its `source` is a test data source, not a string) | realty |
| `realty.listing` | listingId | load listing by id → `RealtyDetailScreen(listing:)` | realty |
| `realty.my` | listingId? | `MyRealtyListingsScreen(highlightListingId)` | realty |
| `shop.item` | itemId | load item by id → `TvShopItemDetailScreen(item:)` | tv_market |
| `jobs.home` | kind? ('ad'\|'service'), adId? | `JobsScreen(kind, highlightAdId)` | jobs |
| `vacancies.home` | adId? | `VacanciesScreen(highlightAdId)` | jobs |
| `car_insurance.home` | — | `openCarInsurance(ctx, phone)` | car_insurance |
| `logistics.home` | — | `LogisticsHomeScreen(ownerId)` | logistics |
| `logistics.order` | orderId | `LogisticsOrderScreen(orderId, ownerId)` | logistics |
| `demand.composer` | intent? | `DemandComposerScreen(adapter from kDemandUiAdapters, intent)` | demand module |
| `tutors.home` | subject? | `openTutorsSection` / `TutorListScreen(subject)` | tutors |
| `relatives.home` | — | `RelativesScreen()` | circles |
| `ev.map` | — | `EvChargingMapScreen()` | ev_charging |
| `wallet.home` | — | `WalletScreen(phone:)` | — |
| `price_search.home` | query? | `PriceSearchScreen(initialQuery)` (Plus rule unchanged) | chatgpt |
| `aralash.home` | query? | `CheapProductsScreen(initialQuery)` | cheap_products_home |
| `bread.home` | productId? | `BreadScreen(highlightProductId)` | bread |
| `carpet.home` | — | `CarpetWashScreen()` | carpet_wash |
| `milk.home` | — | `MilkPickupScreen()` | milk |
| `oil_change.home` | — | `OilChangeHomeScreen()` | oil_change |
| `order.supermarket` | orderId | existing SM order screen (as PushNavigation `supermarket`/orders) | supermarket |
| `order.restaurant` | orderId | `RestaurantOrderScreen(orderId:)` | restaurants |
| `order.wholesale` | orderId | `WholesaleOrderDetailScreen(orderId:, viewerId:)` | wholesale_market |
| `order.business` | orderId | `BusinessOrderScreen(orderId:)` | — |
| `order.courier` | orderId | `CourierTrackingScreen(orderId:)` | — |
| `order.intercity` | bookingId | `IntercityTaxiScreen(openPickupForBookingId:)` | intercity |
| `order.local_taxi` | tripId | existing active-trip screen for an EXISTING trip id only | local_taxi |
| `orders.all` | — | existing customer orders hub | — |

Never targets (lock with a test): `SearchingScreen` without tripId, `MarshrutWaitingScreen`, code-entry screens, any screen that starts a payment or creates a document on open.

## 4. Actions

Two kinds. `idemKey` is generated by the SERVER when the card is created (stable for the card's life, `ai_<16 hex>`), so a double tap / retry reuses it.

### 4.1 `prefill` — level L3; the money step stays in the EXISTING screen

The app fills the existing cart/form and opens the existing checkout; the user confirms there (address, slot, payment, existing price guards). No new money UI.

| action id | payload | app behaviour |
|---|---|---|
| `sm.checkout` | `{ items:[{productId, qtyMilli}], origin:'ai' }` | load `SupermarketController`, put lines, push `SmCheckoutScreen(controller:)` |
| `restaurant.checkout` | `{ restaurantId, items:[{itemId, qty}] }` | open restaurant with cart filled, open its checkout sheet |
| `wholesale.checkout` | `{ productId, packId, qty }` | open product detail + existing checkout sheet prefilled (quote → place stays existing) |
| `holiday.checkout` | `{ basketId, guests?, budget? }` | `openHolidayBasket` / basket flow with these inputs |

### 4.2 `call` — level L4; inline «Тасдиқлайман» calls the existing callable

| action id | callable (region) | payload = callable fields | idempotency field ← idemKey | guard |
|---|---|---|---|---|
| `intercity.book` | `intercityCreateBooking` (us-central1) | driverId, passengers, pricePerSeat, fromCity, toCity, departureTimeMs, district? (+ userName/gender/birthDate filled by APP from profile, never from server card) | `idempotencyKey` | `price_changed` → refresh + re-confirm |
| `restaurant.book` | `placeRestaurantBooking` (us-central1) | restaurantId, guests, startAtMs, note? | `idempotencyKey` | — |
| `demand.create` | `createDemand` (europe-west1) | module, input{type}, + schema fields | `clientRequestId` | schema validated by server |
| `sm.waitlist` | `smWaitlistSubscribe` (us-central1) | productId | — (doc id is natural key) | — |
| `realty.alert` | `createRealtyAlert` (us-central1) | deal, lat, lng, radiusKm, roomsMin?, roomsMax?, priceMax? | `idempotencyKey` | — |
| `sm.list_save` | client store `FirestoreSmListsStore` (not a callable) | name, items[{groupId, varietyId?, offerId?, qty}] | doc id `ai_<idemKey>` | ≤10 lists rule of the store |
| `order.cancel` | `customerCancelOrder` (us-central1) | orderId, reason:'ai_user' | (server key per orderId) | SM only while `new` |
| `intercity.cancel` | `intercityCancelBooking` (us-central1) | bookingId, reason | — | — |
| `restaurant.cancel` | `customerCancelRestaurantOrder` (us-central1) | orderId, reason | — | only `placed` |

The app adds the idempotency field itself from `idemKey`; it MUST ignore any idempotency/identity/price field the server put inside `payload` that is not in this table. After a success the app calls `assistantCardResult(done, refId)` and offers the matching `order.*` target.

Never actions: wallet top-up/withdraw/transfer, `customerConfirmHandover`, delivery/pickup codes, admin/courier callables, ad/splash purchases, realty unlock/packages, Plus purchase.

## 5. Server agent rules

- Tools live in `functions/ava_ai/tools/*.js`; the registry auto-loads every file there (no shared index edits). Tool def: `{ id, kind: 'read'|'quote'|'navigate'|'prepare'|'call'|'plan', level: 0-4, modules: [moduleId], stageMin: 'internal'|'pilot'|'public', description, parameters /*JSON schema*/, handler: async (ctx, args) => ({ data, cards? }) }`.
  `ctx = { db, uid, phone /*canonical, never sent to the model*/, districtId, cfg, lang, now, log, quota }`.
- Identity/scope ONLY from the token (`ctx.uid`); any uid/phone in model args is ignored.
- Before offering a tool: module gate for the user's active district, FAIL-CLOSED for AI (Қ18).
- Tool `data` sent back to the model is PII-stripped (no phone, no address text, no card numbers) (С6).
- Payload JSON limits: depth ≤4, string ≤2000 (= demand schema), array ≤100 (= sm_lists items). `stageMin`: internal = testers, pilot = testers + pilot districts (profile district), public = everyone with the agent enabled.
- Card validator: known type/target/action; object ids must come from tool results of the same turn (tools re-read ownership/state); module open; amounts integers from server data; `expiresAt` set for quotes; max 4 cards/message, max 8 rows/card.
- Loop: ≤3 model rounds, ≤5 tool calls per user message. One user message = 1 counted message (С3).
- Budget: `settings/assistant.dailyBudgetUsd` (default INTERNAL $3) — over budget → tools off, plain chat continues; spend counted in `assistant_budget/{YYYY-MM-DD}` (server-only) from token usage × `modelPrices`.
- Stage: `settings/assistant.agentStage` (`off` default) + `agentTesterIds` + `agentPilotDistrictIds`.
- Memory (С6): facts get `expiresAt` = 180 days; extraction every 5 user messages; tool results never stored as memory.
- Logs: one structured line per turn `{module:'assistant', action, requestId, uidHash, tools:[ids], rounds, inTok, outTok, costMicroUsd, durationMs, result, errorCode}`.

## 6. Levels / modules (С4)

L2 navigate: every module open for the user. L3 prefill: supermarket, holiday, wholesale, restaurants, intercity, car_insurance (open). L4 call: §4.2 list. Holes from proposal §7 keep their modules at L2 only (marshrut fare, logistics pay, realty unlock, carpet/milk until stable keys).
