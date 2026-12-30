-- Life Leech stops at 100 points (10 %) since 2026-12-30: points above the
-- limit go back to the unspent ones. Safe to run again.
UPDATE `character_paragon_points`
SET `unspent_points` = `unspent_points` + (`plifeleech` - 100), `plifeleech` = 100
WHERE `plifeleech` > 100;
