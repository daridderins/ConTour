-- СЕАНС B. Выполнять БЛОКАМИ, не весь файл сразу. Только contour_pr8_check.
-- Сценарий 1: запускается пока транзакция A открыта. CALL должен ожидать, затем выдать «Недостаточно свободных мест».
BEGIN;
SET LOCAL search_path=public;
DO $$ BEGIN IF current_database()<>'contour_pr8_check' THEN RAISE EXCEPTION 'Только contour_pr8_check'; END IF; END $$;
SELECT pg_backend_pid() AS session_b;
SELECT set_config('contour.test_now','2026-11-30 12:00:00+03',true),set_config('contour.actor_id','2',true);
CALL create_booking(32,8,2,NULL);
-- После ожидаемой ошибки выполнить отдельно:
ROLLBACK;

-- Сценарий 2: запускается пока транзакция A открыта. CALL должен ожидать, затем выдать «Бронь не ожидает оплату».
BEGIN;
SET LOCAL search_path=public;
DO $$ BEGIN IF current_database()<>'contour_pr8_check' THEN RAISE EXCEPTION 'Только contour_pr8_check'; END IF; END $$;
-- На исходном наборе второй бухгалтер заблокирован. Используем две сессии одного активного бухгалтера (аккаунт 4).
SELECT set_config('contour.test_now','2026-11-30 12:00:00+03',true),set_config('contour.actor_id','4',true);
CALL register_payment(10,85000,NULL);
-- После ожидаемой ошибки выполнить отдельно:
ROLLBACK;
