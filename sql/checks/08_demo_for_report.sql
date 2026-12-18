-- ConTour | ПР №8: демонстрация для Рисунков 1–4 отчёта.
-- Выполнять только в исходной основной БД contour, целиком через Alt+X.
-- Не включать принудительный COMMIT после каждой команды.
-- Ни одна демонстрационная запись не сохраняется: в конце ROLLBACK.
-- Последовательности IDENTITY могут получить пропуски.
BEGIN ISOLATION LEVEL READ COMMITTED;
SET LOCAL search_path=public;
SET LOCAL TIME ZONE 'Europe/Moscow';
DO $$ BEGIN
 IF current_database()<>'contour' THEN
   RAISE EXCEPTION 'Демонстрацию выполнять только на исходной БД contour';
 END IF;
 PERFORM contour_write_lock();
 IF get_application_status(31) IS DISTINCT FROM 'NEW'
 OR get_available_seats(8) IS DISTINCT FROM 8::bigint
 OR get_booking_total(10) IS DISTINCT FROM 170000::numeric
 OR (SELECT price_per_person FROM tours WHERE tour_id=8) IS DISTINCT FROM 90000::numeric
 THEN RAISE EXCEPTION 'Исходный набор изменён: демонстрация остановлена'; END IF;
END $$;
SELECT set_config('contour.test_now','2026-11-30 12:00:00+03',true);
DROP TABLE IF EXISTS pg_temp.pr8_demo_booking;
DROP TABLE IF EXISTS pg_temp.pr8_demo_payment;
DROP TABLE IF EXISTS pg_temp.pr8_demo_refund;
DROP TABLE IF EXISTS pg_temp.pr8_demo_history;
CREATE TEMP TABLE pr8_demo_booking(
 booking_id integer, application_id integer, tour_id integer,
 status text, mode text, unit_price numeric, total numeric,
 first_deadline timestamptz, final_deadline timestamptz,
 free_before bigint, free_after bigint, application_status text
) ON COMMIT DROP;
CREATE TEMP TABLE pr8_demo_payment(
 seq integer, step text, paid numeric, remaining numeric,
 status text, payment_count bigint, diagnostic text
) ON COMMIT DROP;
CREATE TEMP TABLE pr8_demo_refund(
 seq integer, step text, status text, free_seats bigint,
 refund_amount numeric, confirmed_at timestamptz
) ON COMMIT DROP;
CREATE TEMP TABLE pr8_demo_history(
 audit_id integer, actor text, actor_role text, action_type text,
 entity_type text, old_status text, new_status text, amount text, reason text
) ON COMMIT DROP;
DO $demo$
DECLARE bid integer; pid integer; rid integer; seats bigint; n bigint;
 msg text; state_code text; baseline_audit bigint;
BEGIN
 PERFORM set_config('contour.actor_id','1',true);
 seats:=get_available_seats(8);
 SELECT count(*) INTO baseline_audit FROM audit_logs;
 CALL create_booking(31,8,2,bid);
 INSERT INTO pg_temp.pr8_demo_booking
 SELECT b.booking_id,b.application_id,b.tour_id,b.status::text,
 b.payment_mode::text,b.agreed_unit_price,get_booking_total(bid),
 b.first_payment_deadline,b.final_payment_deadline,seats,get_available_seats(8),
 get_application_status(31)
 FROM bookings b WHERE b.booking_id=bid;
 INSERT INTO tourists(booking_id,last_name,first_name,birth_date,
                     passport_country,passport_number,passport_issue_date)
 VALUES(bid,'Тест','Первый','1990-01-01','Россия','INT-1','2020-01-01'),
       (bid,'Тест','Второй','1991-01-01','Россия','INT-2','2020-01-01');
 PERFORM set_config('contour.actor_id','4',true);
 SELECT count(*) INTO n FROM audit_logs;
 BEGIN
   CALL register_payment(bid,88200,pid);
   RAISE EXCEPTION 'TEST_UNEXPECTED_SUCCESS' USING ERRCODE='P8801';
 EXCEPTION WHEN OTHERS THEN
   GET STACKED DIAGNOSTICS msg=MESSAGE_TEXT,state_code=RETURNED_SQLSTATE;
   IF state_code='P8801' OR position('Недостаточный первый взнос' in msg)=0
   THEN RAISE; END IF;
 END;
 IF get_paid_amount(bid)<>0 OR (SELECT count(*) FROM audit_logs)<>n
 THEN RAISE EXCEPTION 'Ошибочный платёж изменил данные'; END IF;
 INSERT INTO pg_temp.pr8_demo_payment
 SELECT 1,'Отклонён взнос 49%',get_paid_amount(bid),get_remaining_amount(bid),
 b.status::text,(SELECT count(*) FROM payments x WHERE x.booking_id=bid),msg
 FROM bookings b WHERE b.booking_id=bid;
 CALL register_payment(bid,90000,pid);
 INSERT INTO pg_temp.pr8_demo_payment
 SELECT 2,'Предоплата 50%',get_paid_amount(bid),get_remaining_amount(bid),
 b.status::text,(SELECT count(*) FROM payments x WHERE x.booking_id=bid),NULL
 FROM bookings b WHERE b.booking_id=bid;
 CALL register_payment(bid,90000,pid);
 INSERT INTO pg_temp.pr8_demo_payment
 SELECT 3,'Полная оплата',get_paid_amount(bid),get_remaining_amount(bid),
 b.status::text,(SELECT count(*) FROM payments x WHERE x.booking_id=bid),NULL
 FROM bookings b WHERE b.booking_id=bid;
 INSERT INTO pg_temp.pr8_demo_refund
 SELECT 1,'До отмены',b.status::text,get_available_seats(8),NULL,NULL
 FROM bookings b WHERE b.booking_id=bid;
 PERFORM set_config('contour.actor_id','1',true);
 CALL cancel_booking(bid);
 SELECT payment_id INTO STRICT rid FROM payments
 WHERE booking_id=bid AND operation_type='REFUND';
 INSERT INTO pg_temp.pr8_demo_refund
 SELECT 2,'Возврат рассчитан',b.status::text,get_available_seats(8),p.amount,p.confirmed_at
 FROM bookings b JOIN payments p USING(booking_id)
 WHERE b.booking_id=bid AND p.payment_id=rid;
 PERFORM set_config('contour.actor_id','4',true);
 CALL confirm_refund(rid);
 INSERT INTO pg_temp.pr8_demo_refund
 SELECT 3,'Выплата подтверждена',b.status::text,get_available_seats(8),p.amount,p.confirmed_at
 FROM bookings b JOIN payments p USING(booking_id)
 WHERE b.booking_id=bid AND p.payment_id=rid;
 INSERT INTO pg_temp.pr8_demo_history
 SELECT h.audit_id,h.actor,h.actor_role,h.action_type,h.entity_type,
 h.old_status,h.new_status,h.amount,h.reason
 FROM get_booking_history(bid) h;
 IF (SELECT count(*) FROM pg_temp.pr8_demo_history)<>10
 OR (SELECT count(*) FROM audit_logs)<>baseline_audit+10
 OR get_available_seats(8)<>seats
 OR NOT EXISTS(SELECT 1 FROM payments WHERE payment_id=rid
               AND amount=90000 AND confirmed_at IS NOT NULL)
 THEN RAISE EXCEPTION 'Итог демонстрации не соответствует исходному сценарию'; END IF;
END $demo$;
-- Рисунок 1: созданная бронь, условия оплаты и резервирование.
SELECT * FROM pg_temp.pr8_demo_booking;
-- Рисунок 2: ошибочный и два успешных платежа.
SELECT step,paid,remaining,status,payment_count,diagnostic
FROM pg_temp.pr8_demo_payment ORDER BY seq;
-- Рисунок 3: отмена, расчёт возврата, подтверждение выплаты.
SELECT step,status,free_seats,refund_amount,confirmed_at
FROM pg_temp.pr8_demo_refund ORDER BY seq;
-- Рисунок 4: десять автоматически сформированных событий.
SELECT * FROM pg_temp.pr8_demo_history ORDER BY audit_id;
ROLLBACK;
