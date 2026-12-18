-- ConTour | ПР 8, этап 2. Выполнять на исходных данных ПР 7.
BEGIN;
SET LOCAL search_path=public;
SET LOCAL TIME ZONE 'Europe/Moscow';
SELECT set_config('contour.test_now','2026-11-30 12:00:00+03',true);
SELECT set_config('contour.actor_id','1',true);
DROP TABLE IF EXISTS pg_temp.cancellation_results;
CREATE TEMP TABLE cancellation_results(test text,result text,detail text) ON COMMIT DROP;
CREATE OR REPLACE FUNCTION pg_temp.check_cancel(p_test text,p_ok boolean,p_detail text DEFAULT '') RETURNS void LANGUAGE plpgsql AS $$ BEGIN INSERT INTO cancellation_results VALUES(p_test,CASE WHEN p_ok IS TRUE THEN 'PASS' ELSE 'FAIL' END,p_detail); END $$;
CREATE OR REPLACE FUNCTION pg_temp.reject_cancel(p_test text,p_sql text,p_message text) RETURNS void LANGUAGE plpgsql AS $$
DECLARE msg text;
BEGIN
 BEGIN EXECUTE p_sql; RAISE EXCEPTION 'TEST_UNEXPECTED_SUCCESS';
 EXCEPTION WHEN OTHERS THEN GET STACKED DIAGNOSTICS msg=MESSAGE_TEXT; END;
 PERFORM pg_temp.check_cancel(p_test,msg<>'TEST_UNEXPECTED_SUCCESS' AND position(p_message in msg)>0,msg);
END $$;
SELECT pg_temp.check_cancel('01. Возврат 50%',calculate_refund(16,'CANCELLED_CLIENT','2026-12-09 08:00+03')=30000);
SELECT pg_temp.check_cancel('02. Ровно 24 часа: 25%',calculate_refund(16,'CANCELLED_CLIENT','2026-12-09 09:00+03')=15000);
SELECT pg_temp.check_cancel('03. Менее 24 часов: 25%',calculate_refund(16,'CANCELLED_CLIENT','2026-12-09 10:00+03')=15000);
SELECT pg_temp.check_cancel('04. Агентство: 100%',calculate_refund(16,'CANCELLED_AGENCY',contour_now())=60000);
SELECT pg_temp.check_cancel('05. Неоплата: 0%',calculate_refund(13,'CANCELLED_NONPAYMENT',contour_now())=0);
SELECT pg_temp.reject_cancel('06. Неизвестная бронь','SELECT calculate_refund(-999,''CANCELLED_CLIENT'',contour_now())','Бронь не найдена');
SELECT pg_temp.reject_cancel('07. Отмена после начала','SELECT calculate_refund(16,''CANCELLED_CLIENT'',''2026-12-10 09:00+03'')','Тур уже начался');
SELECT pg_temp.check_cancel('08. Список просрочек',(SELECT array_agg(booking_id ORDER BY booking_id) FROM get_overdue_bookings(contour_now()))=ARRAY[4,7,13]);
DO $$ DECLARE n bigint; seats bigint; pid integer; BEGIN
 SELECT count(*) INTO n FROM audit_logs; seats:=get_available_seats(6);
 CALL cancel_booking(16);
 PERFORM pg_temp.check_cancel('09. Отмена оплаченной брони',(SELECT status FROM bookings WHERE booking_id=16)='CANCELLED_CLIENT' AND get_available_seats(6)=seats+2);
 SELECT payment_id INTO pid FROM payments WHERE booking_id=16 AND operation_type='REFUND';
 PERFORM pg_temp.check_cancel('10. Обязательство 50%',EXISTS(SELECT 1 FROM payments WHERE payment_id=pid AND amount=30000 AND confirmed_at IS NULL));
 PERFORM pg_temp.check_cancel('11. Аудит отмены и возврата',(SELECT count(*) FROM audit_logs)=n+2 AND EXISTS(SELECT 1 FROM audit_logs WHERE entity_type='Booking' AND entity_id=16 AND actor_account_id=1 AND new_data->>'status'='CANCELLED_CLIENT') AND EXISTS(SELECT 1 FROM audit_logs WHERE entity_type='Payment' AND entity_id=pid AND actor_account_id=1 AND action_type='INSERT'));
 PERFORM pg_temp.reject_cancel('12. Повторная отмена','CALL cancel_booking(16)','Бронь недоступна');
 PERFORM pg_temp.reject_cancel('13. Повторный возврат','INSERT INTO payments(booking_id,operation_type,amount) VALUES(16,''REFUND'',30000)','повторный возврат');
 PERFORM pg_temp.reject_cancel('14. Менеджер не подтверждает выплату',format('CALL confirm_refund(%s)',pid),'Нет полномочий');
 PERFORM set_config('contour.actor_id','4',true);
 CALL confirm_refund(pid);
 PERFORM pg_temp.check_cancel('15. Подтверждение без изменения суммы',EXISTS(SELECT 1 FROM payments WHERE payment_id=pid AND amount=30000 AND confirmed_at=contour_now()));
 PERFORM pg_temp.check_cancel('16. Аудит выплаты',EXISTS(SELECT 1 FROM audit_logs WHERE entity_type='Payment' AND entity_id=pid AND actor_account_id=4 AND action_type='UPDATE' AND old_data->>'confirmed_at' IS NULL AND new_data->>'confirmed_at' IS NOT NULL));
 PERFORM pg_temp.reject_cancel('17. Повторное подтверждение',format('CALL confirm_refund(%s)',pid),'Возврат недоступен');
 PERFORM pg_temp.reject_cancel('18. Изменение выплаченного возврата',format('UPDATE payments SET amount=1 WHERE payment_id=%s',pid),'финансовых записей запрещено');
 PERFORM pg_temp.reject_cancel('19. Бухгалтер не отменяет бронь','CALL cancel_booking(17)','Нет полномочий');
 PERFORM pg_temp.reject_cancel('20. Бухгалтер не запускает обработчик','CALL process_expired_bookings()','Нет полномочий');
 PERFORM set_config('contour.actor_id','',true);
 SELECT count(*) INTO n FROM audit_logs; seats:=get_available_seats(5);
 CALL process_expired_bookings();
 PERFORM pg_temp.check_cancel('21. Три просрочки отменены',(SELECT count(*) FROM bookings WHERE booking_id IN (4,7,13) AND status='CANCELLED_NONPAYMENT')=3 AND NOT EXISTS(SELECT 1 FROM get_overdue_bookings(contour_now())));
 PERFORM pg_temp.check_cancel('22. Места освобождены',get_available_seats(5)=seats+4);
 PERFORM pg_temp.check_cancel('23. Нет возврата при неоплате',NOT EXISTS(SELECT 1 FROM payments WHERE booking_id IN (4,7,13) AND operation_type='REFUND') AND get_paid_amount(13)=55000);
 PERFORM pg_temp.check_cancel('24. Системный аудит',(SELECT count(*) FROM audit_logs)=n+3 AND (SELECT count(*) FROM audit_logs WHERE entity_type='Booking' AND entity_id IN (4,7,13) AND actor_account_id IS NULL AND actor_role IS NULL AND new_data->>'status'='CANCELLED_NONPAYMENT')=3);
 CALL process_expired_bookings();
 PERFORM pg_temp.check_cancel('25. Повторный запуск без изменений',(SELECT count(*) FROM audit_logs)=n+3);
 PERFORM pg_temp.reject_cancel('26. Нельзя отменить непросроченную бронь','UPDATE bookings SET status=''CANCELLED_NONPAYMENT'' WHERE booking_id=1','Бронь не просрочена');
 PERFORM set_config('contour.actor_id','10',true);
 SELECT count(*) INTO n FROM audit_logs;
 BEGIN
  CALL cancel_tour(8); RAISE EXCEPTION 'TEST_ROLLBACK';
 EXCEPTION WHEN OTHERS THEN
  PERFORM pg_temp.check_cancel('27. Атомарность отмены тура',SQLERRM='TEST_ROLLBACK' AND (SELECT status FROM tours WHERE tour_id=8)='OPEN' AND (SELECT status FROM bookings WHERE booking_id=17)='PAID' AND NOT EXISTS(SELECT 1 FROM payments WHERE booking_id=17 AND operation_type='REFUND') AND (SELECT count(*) FROM audit_logs)=n,SQLERRM);
 END;
 CALL cancel_tour(8);
 PERFORM pg_temp.check_cancel('28. Тур и активные брони отменены',(SELECT status FROM tours WHERE tour_id=8)='CANCELLED' AND (SELECT count(*) FROM bookings WHERE booking_id IN (1,10,17) AND status='CANCELLED_AGENCY')=3);
 PERFORM pg_temp.check_cancel('29. Полные возвраты по фактическим поступлениям',(SELECT count(*) FROM payments WHERE booking_id IN (10,17) AND operation_type='REFUND' AND confirmed_at IS NULL)=2 AND (SELECT sum(amount) FROM payments WHERE booking_id IN (10,17) AND operation_type='REFUND')=255000 AND NOT EXISTS(SELECT 1 FROM payments WHERE booking_id=1 AND operation_type='REFUND'));
 PERFORM pg_temp.check_cancel('30. Исторические отмены сохранены',(SELECT status FROM bookings WHERE booking_id=25)='CANCELLED_CLIENT' AND (SELECT status FROM bookings WHERE booking_id=27)='CANCELLED_NONPAYMENT' AND (SELECT count(*) FROM payments WHERE booking_id=25 AND operation_type='REFUND')=1);
 PERFORM pg_temp.check_cancel('31. Аудит массовой отмены',(SELECT count(*) FROM audit_logs)=n+6 AND EXISTS(SELECT 1 FROM audit_logs WHERE entity_type='Tour' AND entity_id=8 AND actor_account_id=10 AND new_data->>'status'='CANCELLED'));
 PERFORM pg_temp.reject_cancel('32. Повторная отмена тура','CALL cancel_tour(8)','Тур недоступен');
END $$;
SELECT * FROM cancellation_results ORDER BY test;
SELECT count(*) AS total,count(*) FILTER(WHERE result='PASS') AS passed,count(*) FILTER(WHERE result='FAIL') AS failed FROM cancellation_results;
ROLLBACK;
