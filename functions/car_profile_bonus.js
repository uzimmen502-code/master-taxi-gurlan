/**
 * Профил машинаси бонуси (`claimCarProfileBonus`) созламаси — `settings/oil_change`.
 *
 * Эга 2026-12-06: «буни чекла, яқинда янги қарор бераман». Аудит (14 хавф, 7-банд): бонус ечиб олинадиган
 * `bonusBalance`га тушади, шарти — фойдаланувчи ўзи ёзадиган машина майдонлари. Шунинг учун бонус ВАҚТИНЧА
 * ТЎХТАТИЛДИ: қайта ёқиш фақат эга қарори билан — `carProfileBonusEnabled === true`. Ҳужжат йўқ, майдон йўқ
 * ёки бошқа ҳар қандай қиймат — ўчиқ (fail closed).
 */
'use strict';

const CAR_PROFILE_BONUS_DEFAULT = 5000;
/** Эга 2026-12-24 (D4 «ҳа»): «AVA оилавий бонус» машина бонуси билан алмаштирилди — callable доимий ёпиқ. */
const CAR_PROFILE_BONUS_RETIRED = true;

function carProfileBonusSettings(raw) {
  const d = raw && typeof raw === 'object' ? raw : {};
  const parsed = parseInt(String(d.carProfileBonusAmount ?? CAR_PROFILE_BONUS_DEFAULT), 10);
  const amount = Number.isFinite(parsed) && parsed > 0 && parsed <= 100000 ? parsed : CAR_PROFILE_BONUS_DEFAULT;
  return { enabled: d.carProfileBonusEnabled === true, amount };
}

module.exports = { carProfileBonusSettings, CAR_PROFILE_BONUS_DEFAULT, CAR_PROFILE_BONUS_RETIRED };
