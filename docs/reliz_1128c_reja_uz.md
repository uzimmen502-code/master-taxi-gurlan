# Релиз 1128c — интеграция ва deploy режаси (эга «бирга чиқар», 2026-11-29)

Ҳолат: **implementation completed, verification pending (deploy ҚИЛИНМАГАН, production'га ёзилмаган).**
Deploy — лидер сессия. Partner payout ва реклама маркази КИРИТИЛМАГАН.

Шохчалар: сервер `rel/1128c-srv` (worktree `D:\projects\ava_gurlan\.claude\worktrees\rel-1128c-srv`),
мижоз `rel/1128c-client` (worktree `D:\projects\ava_gurlan\.claude\worktrees\rel-1128c-client`).

## 0. Жонли ҳолат (2026-11-29, фақат ўқиш билан текширилди)

| Қисм | Жонли | Қандай текширилди |
|---|---|---|
| Hosting | `feat/tutors` **bf24bdca**; user `07F99A67FCC7`, admin `5D52641871DA`, SW `7A5496E9` (597 B); release 2026-11-29 01:23:37 | жонли `main.dart.js` / `admin/main.dart.js` SHA-256 = `.claude/worktrees/tutors/build/hosting` (280 файл); `hosting:channel:list` — **CONFIRMED** |
| Firestore rules | ruleset **b91ed88e** (153 170 B, 2026-11-28 19:17:43Z) | `rel/1128c-srv` даги `build_firestore_rules.js` чиқиши жонли манбага **байтма-байт тенг** — **CONFIRMED** |
| Storage rules | ruleset **e02d29aa** (2026-10-31 05:07:40Z) | REST орқали манба олинди; `rel/1128c-srv` `storage.rules` = жонли + фақат `import_staging` блоки — **CONFIRMED** |
| Functions (default) | 654 функция. 15:30Z дан кейин: 18 supermarket (16:00Z) = **26cfc145**; tutorTrack / adminTutorSetState / tutorsTgRefresh (19:16Z) = **54d7b825**; tutorSaveProfile v3 (20:12Z) = **7eefe3bd** | GCF манба zip'лари (`gcf-sources-…/version-N`) git blob'лари билан солиштирилди: 0 фарқ — **CONFIRMED**. Қолган default функциялар = 26cfc145 / аввалги релизлар (1128b ҳужжати; **INFERRED**) |
| Functions (demand) | 77 export; 1128b да 26cfc145 дан 17 таси | бу релизда `functions_demand/` ўзгармаган |

## 1. Бирлаштириш

### Сервер `rel/1128c-srv` (асос 26cfc145 = origin/feat/ev-trip-planner)
| # | Шохча | SHA | Зиддият |
|---|---|---|---|
| 1 | origin/feat/tutors-srv (ЖОНЛИ, mainline'да йўқ эди) | 7eefe3bd | йўқ |
| 2 | origin/fix/same-device-reinstall | 600983f5 | йўқ |
| 3 | origin/feat/bulk-images-srv (ичида feat/owner-1128c-srv 472bd17d) | 25f77016 | йўқ |
| 4 | origin/fix/birth-hints-srv | 6399e80f | йўқ |

`functions/package.json`: фақат test скриптлари қўшилди, янги npm боғлиқлик йўқ. `firestore.indexes.json`, `firebase.json`, `functions_demand/` — ўзгармаган.

### Мижоз `rel/1128c-client` (асос жонли bf24bdca)
| # | Шохча | SHA | Зиддият ва ечим |
|---|---|---|---|
| 1 | origin/feat/ad-banners-uiux | 97845f8f | йўқ (bf24bdca устида) |
| 2 | origin/feat/owner-1128c | 5125a833 | `home_lite_cards.dart` — ad-banners варианти қолдирилди (қатъий 100×64 расм, сарлавҳа 2 қатор устувор, изоҳ қатори ҳисобланади; узун «Вакансиялар: Бўш иш ўринлари» учун ad-banners'да алоҳида тест бор). owner-1128c нинг «3 қатор + IntrinsicHeight» варианти ОЛИНМАДИ — иккаласи бир муаммони ечади, кейинги (11-29) вариант ғолиб. `splash_ad_test.dart` — иккала ният: `findRichText` + `AppLaunchSplash.displayDuration` (5 с) |
| 3 | origin/feat/all-services-1128 | 833f91c1 | йўқ |
| 4 | origin/fix/birth-optional | ecd04515 | 3 тил файли — калит даражасида 3-йўлли бирлашув (+6, ўзгарган 2, ўчирилган 1 `ob_err_birth_required`; кодда ишлатилмайди) |
| 5 | origin/feat/bulk-images | f38deb2e | 3 тил файли — калит бирлашуви (+70 `bimg_*`), зиддиятсиз |

Текширилди: `vacancies` карточкаси «Эълон ва хизматлар»да БИР марта (`homeAdsServicesCardIds`); `vac_title` = «Вакансиялар: Бўш иш ўринлари» / «Vakansiyalar: Böş iş örinlari» / «Вакансии: свободные рабочие места»; Танишув 18..50 (`kDatingMinViewerAge`/`kDatingMaxViewerAge`) + сана йўқ бўлса `dating_birth` изоҳи; «Пул ечиш» туғилган сана йўқ бўлса `onPressed: null` + `wlt_wd_birth_required`; бўлимлар орасида `kHomeSectionGap = 12`, сарлавҳа → контент `kHomeSectionTitleGap = 1`; splash `displayDuration = 5 с`.

## 2. Тестлар (ҳақиқатан ишга туширилди)

| Тўплам | Натижа |
|---|---|
| `flutter analyze` (мижоз) | 69 issue, 7 error — ҳаммаси `third_party/video_player_android/pigeons` (эски база); янги хато йўқ |
| `flutter test` тўлиқ (мижоз) | **5228 passed / 33 skipped / 0 failed** |
| functions/test, `run_all_suites.js` (ҳар файл тоза эмулятор, портлар 18741–18744 / 19741–19742, `demo-testall-1128c`) | **280 файл: 280 ўтди, 0 йиқилди** |
| functions_demand `node test/run_all.js` | **1165 тест, 0 хато** |
| functions_demand/test, `run_all_suites.js` | **64 файл: 64 ўтди, 0 йиқилди** |
| `index.js` юкланиши | default **576** export (жонли 26cfc145 565 + tutors 4 + bulk-images 7), demand **77** |
| `build_firestore_rules.js --check` | 293 133 → **153 170 B** (чегара 262 144, бўш 108 974), токенлар бир хил; жонли b91ed88e га тенг |

## 3. Функциялар фарқи (fp.js усули)

Иккала дарахтда `index.js` ҳақиқатан юкланди (export + `__endpoint` конфиги), ҳар функциянинг статик ёпилиши
(export танаси + ишлатган top-level декларациялар + `require` модуллари, изоҳсиз) SHA-1 билан солиштирилди.
База: default = 26cfc145 (`rel-1128b-srv` worktree); tutorSaveProfile = 7eefe3bd; tutorTrack / adminTutorSetState /
tutorsTgRefresh = 54d7b825 (жонли манбалари).

Натижа: **янги 7, функционал ўзгарган 15, фақат умумий модул (нейтрал) 14, конфиг-фарқ 0, ўчирилган 0, бир хил 540.**

### 3a. ЯНГИ (7) — bulk-images
wholesaleBulkImagesPreview, wholesaleBulkImagesConfirm, adminSupermarketBulkImagesPreview, adminSupermarketBulkImagesConfirm,
partnerSupermarketBulkImagesPreview, partnerSupermarketBulkImagesConfirm, cleanupImportStaging (pubsub `40 4 * * *`).

### 3b. ФУНКЦИОНАЛ ЎЗГАРГАН (15)
- Excel import 7 MB / 1000 қатор (472bd17d): adminSupermarketImportTemplate, adminSupermarketImportPreview,
  adminSupermarketImportConfirm, partnerSupermarketImportTemplate, partnerSupermarketImportPreview,
  partnerSupermarketImportConfirm, wholesaleImportTemplate, wholesaleImportPreview, wholesaleImportConfirm (9)
- Ўша телефон қайта ўрнатилса (600983f5): checkDeviceBinding, adminListDeviceApprovals, adminDecideDeviceApproval (3)
- Пул ечиш — туғилган сана (6399e80f): requestWalletWithdraw, telegramWalletBotWebhook, confirmPayout (3)

### 3c. НЕЙТРАЛ (14) — deploy ШАРТ ЭМАС
Ёпилишига кирган умумий модулда фақат ЯНГИ ёрдамчи/матн қўшилган, бу функциялар уларни чақирмайди:
- `device_security.js` (`makeDeviceSecurity` ичига `sameDeviceDenial`, `resolveRequestsOnReinstall`, `reinstalled` матни;
  `adminDecidable` фақат admin list/decide'да): requestDeviceTransfer, respondDeviceTransfer, adminAutoApproveDeviceBinding,
  adminManualApproveDeviceBinding, adminRejectDeviceBinding, qrLoginStart, qrLoginPeek, qrLoginApprove, qrLoginConsume,
  qrWebSessionHeartbeat, qrWebSessionsList, qrWebSessionRevoke (12)
- `tutors.js` `TEXT` жадвалига нарх/сертификат хато матнлари қўшилган: tutorTrack, adminTutorSetState (2)

### 3d. Demand — ўзгармаган, deploy йўқ. `functions:delete` — йўқ.

## 4. Deploy тартиби (лидер; ҳар қадам алоҳида буйруқ)

Ҳар қадамдан олдин гвард: жонли ҳолат §0 даги билан тенгми (hosting хеши, rules release, функциялар `updateTime`).
Бошқа сессия орада deploy қилган бўлса — тўхта ва унинг ўзгаришини асосга қўш.

1. **Storage rules — АЛОҲИДА** (bulk-images staging; функция ва hosting'дан ОЛДИН):
   `firebase deploy --project master-taxi-gurlan --only storage --config D:\projects\ava_gurlan\.claude\worktrees\rel-1128c-srv\firebase.json`
   Олдин: жонли release ҳали e02d29aa эканини REST билан текшир. Кейин: янги ruleset манбаси = `rel-1128c-srv\storage.rules`.
   Rollback: `PATCH .../releases/firebase.storage/master-taxi-gurlan.firebasestorage.app` → `rulesets/e02d29aa-6271-46ce-8bf8-4039261ba08a`.
2. **Firestore rules — DEPLOY ЙЎҚ** (қурилган нусха жонли b91ed88e га байтма-байт тенг).
3. **Functions (default), номи бўйича, `rel-1128c-srv` дан** (22 та = 3a + 3b):
   `firebase deploy --project master-taxi-gurlan --config D:\projects\ava_gurlan\.claude\worktrees\rel-1128c-srv\firebase.json --only "functions:default:wholesaleBulkImagesPreview,functions:default:wholesaleBulkImagesConfirm,functions:default:adminSupermarketBulkImagesPreview,functions:default:adminSupermarketBulkImagesConfirm,functions:default:partnerSupermarketBulkImagesPreview,functions:default:partnerSupermarketBulkImagesConfirm,functions:default:cleanupImportStaging"`
   `firebase deploy --project master-taxi-gurlan --config D:\projects\ava_gurlan\.claude\worktrees\rel-1128c-srv\firebase.json --only "functions:default:adminSupermarketImportTemplate,functions:default:adminSupermarketImportPreview,functions:default:adminSupermarketImportConfirm,functions:default:partnerSupermarketImportTemplate,functions:default:partnerSupermarketImportPreview,functions:default:partnerSupermarketImportConfirm,functions:default:wholesaleImportTemplate,functions:default:wholesaleImportPreview,functions:default:wholesaleImportConfirm"`
   `firebase deploy --project master-taxi-gurlan --config D:\projects\ava_gurlan\.claude\worktrees\rel-1128c-srv\firebase.json --only "functions:default:checkDeviceBinding,functions:default:adminListDeviceApprovals,functions:default:adminDecideDeviceApproval,functions:default:requestWalletWithdraw,functions:default:telegramWalletBotWebhook,functions:default:confirmPayout"`
   ⚠ Ҳеч қачон номсиз `--only functions`. `functions/node_modules` — ҲАҚИҚИЙ (`npm ci`, junction эмас). `--force` йўқ.
   Кейин: `gcloud functions list` — 22 тасининг `updateTime` янги, 7 янгиси бор (жами 661), minInstances кутилмаган ўзгармаган.
   Rollback: ўзгарган 15 тасини `rel-1128b-srv` (26cfc145) worktree'дан номи бўйича қайта deploy; 7 янгисини
   `firebase functions:delete <номлар> --region us-central1` (эга OK).
4. **Hosting — `rel-1128c-client` build'идан** (функциялардан КЕЙИН; мижоз янги callable'ларни чақиради):
   гвард — жонли `main.dart.js` = `07F99A67FCC7`, `admin/main.dart.js` = `5D52641871DA` (ҳали bf24bdca) бўлсин;
   `firebase deploy --project master-taxi-gurlan --only hosting:master-taxi-gurlan --config D:\projects\ava_gurlan\.claude\worktrees\rel-1128c-client\firebase.json`
   Build: `build/hosting` 280 файл (жонли build билан рўйхат бир хил), фарқ 10: 2 bundle + 3+3 тил + 2 `.last_build_id`
   (`**/.*` ignore — юкланмайди). user `C4521D071763`, admin `7C33044CDCC7`, SW `7A5496E9` (иккаласи), 6 APK = жонли.
   Тил: +76 калит ×3 (70 `bimg_*`, 6 туғилган сана), −1 (`ob_err_birth_required`), ўзгарган 6 (`vac_title`,
   `wsimp_step_upload_help`, `wsimp_err_file_too_large`, `wsimp_err_too_many_rows`, `ob_birth_enter`,
   `reverify_profile_incomplete_hint`); admin тил = user тил.
   Кейин: хешлар, release вақти, тил файллари, SW, 6 APK URL (`downloads/`, `admin/downloads/`) 200 + APK content-type.
   Rollback: bf24bdca build `D:\projects\ava_gurlan\.claude\worktrees\tutors\build\hosting` ни қайта deploy.

## 5. Эга созламалари / очиқ масалалар

- Янги feature flag йўқ: «Расмларни оммавий юклаш» deploy'дан кейин тасдиқланган Улгуржи/Хитой сотувчиси,
  супермаркет админи ва ҳамкорига дарров кўринади. Босқичли чиқариш керакми — **UNKNOWN** (эга ҳал қилади).
- Splash: ҳаволали пуллик креатив босилса рекламачи ҳаволаси (`splashTapOpensLink`) — **PROPOSED** (owner-1128c), эга тасдиқлаши керак.
- Ўша телефон қайта ўрнатилиши фақат Android (androidId + brand/model/device/product); iOS/web — йўқ (600983f5 изоҳи).
- Мобил фойдаланувчиларга мижоз ўзгаришлари фақат янги APK билан етади (APK алоҳида рухсат билан).
- Визуал текширув (web build'да бош саҳифа карточкалари, 320 dp да «Вакансиялар: Бўш иш ўринлари») — deploy'дан олдин лидер кўради.
