-- СЕАНС A. Выполнять БЛОКАМИ, не весь файл сразу. Только contour_pr8_check.
-- Сценарий 1. Выполни первый блок, оставь транзакцию открытой.
BEGIN;
SET LOCAL search_path=public;
DO $$ BEGIN IF current_database()<>'contour_pr8_check' THEN RAISE EXCEPTION 'Только contour_pr8_check'; END IF; END $$;
SELECT set_config('contour.test_now','2026-11-30 12:00:00+03',true),set_config('contour.actor_id','1',true);
CALL create_booking(31,8,2,NULL);
SELECT pg_backend_pid() AS session_a,get_available_seats(8) AS free_seats;
-- СТОП: запусти сценарий 1 в сеансе B. Когда B ожидает блокировку, отдельно выполни следующую строку.
COMMIT;
-- После ошибки в B и ROLLBACK в B проверь результат:
SELECT get_available_seats(8)=0 AND (SELECT count(*) FROM bookings WHERE application_id IN (31,32))=1 AND EXISTS(SELECT 1 FROM bookings WHERE application_id=31) AS capacity_pass;

-- Сценарий 2. Новый блок. Оплачиваем весь остаток брони №10 и ждём второго бухгалтера.
BEGIN;
SET LOCAL search_path=public;
DO $$ BEGIN IF current_database()<>'contour_pr8_check' THEN RAISE EXCEPTION 'Только contour_pr8_check'; END IF; END $$;
SELECT set_config('contour.test_now','2026-11-30 12:00:00+03',true),set_config('contour.actor_id','4',true);
CALL register_payment(10,85000,NULL);
SELECT pg_backend_pid() AS session_a,get_remaining_amount(10) AS remaining;
-- СТОП: запусти сценарий 2 в сеансе B. Когда B ожидает блокировку, отдельно выполни следующую строку.
COMMIT;
-- После ошибки в B и ROLLBACK в B проверь результат:
SELECT get_booking_total(10)=170000 AND get_paid_amount(10)=170000 AND get_remaining_amount(10)=0 AND (SELECT status FROM bookings WHERE booking_id=10)='PAID' AND (SELECT count(*) FROM payments WHERE booking_id=10 AND operation_type<>'REFUND')=2 AS payment_pass;
