-- ConTour | ПР 8: единое регрессионное и интеграционное тестирование.
-- Запускать целиком на исходном наборе ПР 7. Итоговые SELECT выполняются до ROLLBACK.
BEGIN;
SET LOCAL search_path=public;
SET LOCAL TIME ZONE 'Europe/Moscow';
DO $$ BEGIN PERFORM contour_write_lock(); END $$;
DROP TABLE IF EXISTS pg_temp.ct_all_summary;
DROP TABLE IF EXISTS pg_temp.ct_all_details;
DROP TABLE IF EXISTS pg_temp.ct_all_diagnostics;
DROP TABLE IF EXISTS pg_temp.ct_baseline;
CREATE TEMP TABLE ct_all_summary(stage text,planned integer,total integer,passed integer,failed integer,not_completed integer,execution_errors integer,result text) ON COMMIT DROP;
CREATE TEMP TABLE ct_all_details(stage text,test text,result text,detail text) ON COMMIT DROP;
CREATE TEMP TABLE ct_all_diagnostics(stage text,step text,sqlstate_code text,message text,context text) ON COMMIT DROP;
CREATE TEMP TABLE ct_baseline(table_name text,before_hash text,after_hash text) ON COMMIT DROP;
-- Fingerprint all 15 tables; identity sequence counters are intentionally excluded.
CREATE OR REPLACE FUNCTION pg_temp.ct_fingerprint(p_table text) RETURNS text LANGUAGE plpgsql AS $$
DECLARE h text;
BEGIN
 EXECUTE format($finger$SELECT md5(coalesce(string_agg(to_jsonb(x)::text,chr(10) ORDER BY to_jsonb(x)::text COLLATE "C"),'')) FROM public.%I x$finger$,p_table) INTO h;
 RETURN h;
END $$;
INSERT INTO ct_baseline(table_name,before_hash)
SELECT x,pg_temp.ct_fingerprint(x) FROM unnest(ARRAY['roles','employees','accounts','clients','applications','tours','tour_cities','hotels','transfers','excursions','tour_guides','bookings','tourists','payments','audit_logs']) AS t(x);
-- Every test group is run inside an exception block: deliberate rollback after capturing results.

DO $suite_1$
DECLARE v_total integer:=0; v_pass integer:=0; v_fail integer:=0; v_distinct integer:=0; v_err integer:=0;
 v_details jsonb:='[]'; v_diagnostics jsonb:='[]'; v_step text:='Подготовка'; v_code text; v_msg text; v_context text;
BEGIN
 BEGIN
  v_step:='06_test_core.sql: команда 1';
  EXECUTE $sql_1_1$SET LOCAL search_path=public$sql_1_1$;
  v_step:='06_test_core.sql: команда 2';
  EXECUTE $sql_1_2$SET LOCAL TIME ZONE 'Europe/Moscow'$sql_1_2$;
  v_step:='06_test_core.sql: команда 3';
  EXECUTE $sql_1_3$SELECT set_config('contour.test_now','2026-11-30 12:00:00+03',true)$sql_1_3$;
  v_step:='06_test_core.sql: команда 4';
  EXECUTE $sql_1_4$SELECT set_config('contour.actor_id','1',true)$sql_1_4$;
  v_step:='06_test_core.sql: команда 5';
  EXECUTE $sql_1_5$DROP TABLE IF EXISTS pg_temp.core_results$sql_1_5$;
  v_step:='06_test_core.sql: команда 6';
  EXECUTE $sql_1_6$CREATE TEMP TABLE core_results(test text, result text, detail text) ON COMMIT DROP$sql_1_6$;
  v_step:='06_test_core.sql: команда 7';
  EXECUTE $sql_1_7$CREATE OR REPLACE FUNCTION pg_temp.check_core(p_test text,p_ok boolean,p_detail text DEFAULT '') RETURNS void LANGUAGE plpgsql AS $$ BEGIN INSERT INTO core_results VALUES(p_test,CASE WHEN p_ok IS TRUE THEN 'PASS' ELSE 'FAIL' END,p_detail); END $$$sql_1_7$;
  v_step:='06_test_core.sql: команда 8';
  EXECUTE $sql_1_8$CREATE OR REPLACE FUNCTION pg_temp.reject_core(p_test text,p_sql text,p_message text) RETURNS void LANGUAGE plpgsql AS $$
DECLARE msg text; ok boolean;
BEGIN
 BEGIN
  EXECUTE p_sql;
  RAISE EXCEPTION 'TEST_UNEXPECTED_SUCCESS';
 EXCEPTION WHEN OTHERS THEN
  GET STACKED DIAGNOSTICS msg=MESSAGE_TEXT;
  ok:=position(p_message in msg)>0 AND msg<>'TEST_UNEXPECTED_SUCCESS';
 END;
 PERFORM pg_temp.check_core(p_test,ok,msg);
END $$$sql_1_8$;
  v_step:='06_test_core.sql: команда 9';
  EXECUTE $sql_1_9$SELECT pg_temp.check_core('01. Занято мест',get_occupied_seats(5)=6)$sql_1_9$;
  v_step:='06_test_core.sql: команда 10';
  EXECUTE $sql_1_10$SELECT pg_temp.check_core('02. Свободно мест',get_available_seats(5)=0)$sql_1_10$;
  v_step:='06_test_core.sql: команда 11';
  EXECUTE $sql_1_11$SELECT pg_temp.check_core('03. Заполненность',get_tour_occupancy(5)=100)$sql_1_11$;
  v_step:='06_test_core.sql: команда 12';
  EXECUTE $sql_1_12$SELECT pg_temp.check_core('04. Историческая стоимость',get_booking_total(10)=170000)$sql_1_12$;
  v_step:='06_test_core.sql: команда 13';
  EXECUTE $sql_1_13$SELECT pg_temp.check_core('05. Поступления',get_paid_amount(10)=85000)$sql_1_13$;
  v_step:='06_test_core.sql: команда 14';
  EXECUTE $sql_1_14$SELECT pg_temp.check_core('06. Остаток',get_remaining_amount(10)=85000)$sql_1_14$;
  v_step:='06_test_core.sql: команда 15';
  EXECUTE $sql_1_15$SELECT pg_temp.check_core('07. Несуществующая бронь',get_booking_total(-999) IS NULL AND get_paid_amount(-999) IS NULL)$sql_1_15$;
  v_step:='06_test_core.sql: команда 16';
  EXECUTE $sql_1_16$SELECT pg_temp.check_core('08. Граница 14 суток',mode='FULL' AND first_deadline=TIMESTAMPTZ '2026-12-01 12:00+03' AND first_deadline=final_deadline) FROM calculate_payment_deadlines('2026-11-30 12:00+03','2026-12-14 12:00+03')$sql_1_16$;
  v_step:='06_test_core.sql: команда 17';
  EXECUTE $sql_1_17$SELECT pg_temp.check_core('09. До выезда менее суток',mode='FULL' AND final_deadline=TIMESTAMPTZ '2026-11-30 18:00+03') FROM calculate_payment_deadlines('2026-11-30 12:00+03','2026-11-30 18:00+03')$sql_1_17$;
  v_step:='06_test_core.sql: команда 18';
  EXECUTE $sql_1_18$SELECT pg_temp.check_core('10. Сроки совпадают',mode='STANDARD' AND first_deadline=final_deadline) FROM calculate_payment_deadlines('2026-11-30 12:00+03','2026-12-15 12:00+03')$sql_1_18$;
  v_step:='06_test_core.sql: команда 19';
  EXECUTE $sql_1_19$SELECT pg_temp.reject_core('11. Тур начался',$q$SELECT * FROM calculate_payment_deadlines('2026-11-30 12:00+03','2026-11-30 12:00+03')$q$,'Тур уже начался')$sql_1_19$;
  v_step:='06_test_core.sql: команда 20';
  EXECUTE $sql_1_20$DO $$ DECLARE bid integer; pid integer; n bigint; BEGIN
 CALL create_booking(31,8,2,bid);
 PERFORM pg_temp.check_core('12. Создание стандартной брони',EXISTS(SELECT 1 FROM bookings WHERE booking_id=bid AND status='WAITING_PREPAYMENT' AND agreed_unit_price=90000 AND first_payment_deadline='2026-12-02 12:00+03' AND final_payment_deadline='2026-12-11 09:00+03'));
 PERFORM pg_temp.check_core('13. Резервирование мест',get_available_seats(8)=6);
 PERFORM pg_temp.check_core('14. Аудит создания', (SELECT count(*) FROM audit_logs WHERE entity_type='Booking' AND entity_id=bid AND action_type='INSERT' AND actor_account_id=1 AND new_data->>'status'='WAITING_PREPAYMENT')=1);
 PERFORM pg_temp.reject_core('15. Повторная бронь','CALL create_booking(31,8,2,NULL)','уже есть бронь');
 PERFORM pg_temp.reject_core('16. Нет мест','CALL create_booking(32,5,2,NULL)','Недостаточно свободных мест');
 PERFORM pg_temp.reject_core('17. Закрытая заявка','CALL create_booking(37,13,2,NULL)','Заявка недоступна');
 PERFORM set_config('contour.actor_id','4',true);
 SELECT count(*) INTO n FROM audit_logs;
 PERFORM pg_temp.reject_core('18. Предоплата менее 50%',format('CALL register_payment(%s,88200,NULL)',bid),'Недостаточный первый взнос');
 PERFORM pg_temp.check_core('19. После отказа нет изменений',get_paid_amount(bid)=0 AND (SELECT count(*) FROM audit_logs)=n AND (SELECT status FROM bookings WHERE booking_id=bid)='WAITING_PREPAYMENT');
 CALL register_payment(bid,90000,pid);
 PERFORM pg_temp.check_core('20. Предоплата 50%',get_remaining_amount(bid)=90000 AND (SELECT status FROM bookings WHERE booking_id=bid)='WAITING_BALANCE');
 PERFORM pg_temp.check_core('21. Два события аудита',(SELECT count(*) FROM audit_logs)=n+2 AND EXISTS(SELECT 1 FROM audit_logs WHERE entity_type='Payment' AND entity_id=pid AND actor_account_id=4));
 PERFORM pg_temp.reject_core('22. Переплата',format('CALL register_payment(%s,90001,NULL)',bid),'превышает остаток');
 CALL register_payment(bid,90000,pid);
 PERFORM pg_temp.check_core('23. Полная оплата',get_remaining_amount(bid)=0 AND (SELECT status FROM bookings WHERE booking_id=bid)='PAID');
 PERFORM pg_temp.reject_core('24. Изменение платежа',format('UPDATE payments SET amount=1 WHERE payment_id=%s',pid),'финансовых записей запрещено');
 PERFORM pg_temp.reject_core('25. Удаление платежа',format('DELETE FROM payments WHERE payment_id=%s',pid),'финансовых записей запрещено');
 PERFORM pg_temp.reject_core('26. Просрочка','CALL register_payment(4,80000,NULL)','Срок оплаты истёк');
 PERFORM pg_temp.reject_core('27. Поздняя бронь: частичная оплата','CALL register_payment(8,30000,NULL)','Недостаточный первый взнос');
 CALL register_payment(8,60000,pid);
 PERFORM pg_temp.check_core('28. Поздняя бронь: полная оплата',(SELECT status FROM bookings WHERE booking_id=8)='PAID');
 PERFORM pg_temp.reject_core('29. Подмена статуса','UPDATE bookings SET status=''PAID'' WHERE booking_id=2','Недопустимый переход');
 PERFORM set_config('contour.actor_id','5',true);
 PERFORM pg_temp.reject_core('30. Заблокированный бухгалтер','CALL register_payment(2,65000,NULL)','Нет полномочий');
 PERFORM set_config('contour.actor_id','1',true);
 PERFORM pg_temp.reject_core('31. Чужая роль','CALL register_payment(2,65000,NULL)','Нет полномочий');
 PERFORM set_config('contour.actor_id','10',true);
 PERFORM pg_temp.reject_core('32. Уменьшение вместимости','UPDATE tours SET capacity=1 WHERE tour_id=5','Недопустимое изменение вместимости');
 UPDATE tours SET price_per_person=95000 WHERE tour_id=8;
 PERFORM pg_temp.check_core('33. Цена брони не меняется',get_booking_total(bid)=180000);
 PERFORM pg_temp.reject_core('34. Изменение дат тура','UPDATE tours SET end_at=end_at+interval ''1 hour'' WHERE tour_id=8','Даты тура с бронями неизменяемы');
 PERFORM pg_temp.reject_core('35. Защита аудита','DELETE FROM audit_logs WHERE audit_id=1','журнала запрещено');
 -- Искусственная ошибка после успешного INSERT: проверяется откат брони и аудита.
 PERFORM set_config('contour.actor_id','3',true);
 SELECT count(*) INTO n FROM audit_logs;
 BEGIN
  bid:=NULL; CALL create_booking(33,9,2,bid); RAISE EXCEPTION 'TEST_ROLLBACK';
 EXCEPTION WHEN OTHERS THEN
  PERFORM pg_temp.check_core('36. Атомарность при ошибке',SQLERRM='TEST_ROLLBACK' AND NOT EXISTS(SELECT 1 FROM bookings WHERE application_id=33) AND (SELECT count(*) FROM audit_logs)=n,SQLERRM);
 END;
END $$$sql_1_20$;
  SELECT count(*),count(*) FILTER(WHERE result='PASS'),count(*) FILTER(WHERE result='FAIL'),count(DISTINCT test),coalesce(jsonb_agg(to_jsonb(r) ORDER BY test),'[]'::jsonb)
  INTO v_total,v_pass,v_fail,v_distinct,v_details FROM core_results r;
  RAISE EXCEPTION 'GROUP_FINISHED_ROLLBACK' USING ERRCODE='P8802';
 EXCEPTION WHEN OTHERS THEN
  GET STACKED DIAGNOSTICS v_code=RETURNED_SQLSTATE,v_msg=MESSAGE_TEXT,v_context=PG_EXCEPTION_CONTEXT;
  IF v_code<>'P8802' THEN
   v_err:=v_err+1;
   INSERT INTO ct_all_diagnostics VALUES('01. Бронирование и оплата',v_step,v_code,v_msg,v_context);
  END IF;
 END;
 INSERT INTO ct_all_summary VALUES('01. Бронирование и оплата',36,v_total,v_pass,v_fail,greatest(36-v_total,0),v_err,
 CASE WHEN v_total=36 AND v_distinct=36 AND v_pass=36 AND v_fail=0 AND v_err=0 THEN 'PASS' ELSE 'FAIL' END);
 INSERT INTO ct_all_details SELECT '01. Бронирование и оплата',x.test,x.result,x.detail FROM jsonb_to_recordset(v_details) AS x(test text,result text,detail text);
 INSERT INTO ct_all_diagnostics SELECT '01. Бронирование и оплата',x.step,x.sqlstate_code,x.message,x.context FROM jsonb_to_recordset(v_diagnostics) AS x(step text,sqlstate_code text,message text,context text);
END $suite_1$;

DO $suite_2$
DECLARE v_total integer:=0; v_pass integer:=0; v_fail integer:=0; v_distinct integer:=0; v_err integer:=0;
 v_details jsonb:='[]'; v_diagnostics jsonb:='[]'; v_step text:='Подготовка'; v_code text; v_msg text; v_context text;
BEGIN
 BEGIN
  v_step:='06_test_cancellations.sql: команда 1';
  EXECUTE $sql_2_1$SET LOCAL search_path=public$sql_2_1$;
  v_step:='06_test_cancellations.sql: команда 2';
  EXECUTE $sql_2_2$SET LOCAL TIME ZONE 'Europe/Moscow'$sql_2_2$;
  v_step:='06_test_cancellations.sql: команда 3';
  EXECUTE $sql_2_3$SELECT set_config('contour.test_now','2026-11-30 12:00:00+03',true)$sql_2_3$;
  v_step:='06_test_cancellations.sql: команда 4';
  EXECUTE $sql_2_4$SELECT set_config('contour.actor_id','1',true)$sql_2_4$;
  v_step:='06_test_cancellations.sql: команда 5';
  EXECUTE $sql_2_5$DROP TABLE IF EXISTS pg_temp.cancellation_results$sql_2_5$;
  v_step:='06_test_cancellations.sql: команда 6';
  EXECUTE $sql_2_6$CREATE TEMP TABLE cancellation_results(test text,result text,detail text) ON COMMIT DROP$sql_2_6$;
  v_step:='06_test_cancellations.sql: команда 7';
  EXECUTE $sql_2_7$CREATE OR REPLACE FUNCTION pg_temp.check_cancel(p_test text,p_ok boolean,p_detail text DEFAULT '') RETURNS void LANGUAGE plpgsql AS $$ BEGIN INSERT INTO cancellation_results VALUES(p_test,CASE WHEN p_ok IS TRUE THEN 'PASS' ELSE 'FAIL' END,p_detail); END $$$sql_2_7$;
  v_step:='06_test_cancellations.sql: команда 8';
  EXECUTE $sql_2_8$CREATE OR REPLACE FUNCTION pg_temp.reject_cancel(p_test text,p_sql text,p_message text) RETURNS void LANGUAGE plpgsql AS $$
DECLARE msg text;
BEGIN
 BEGIN EXECUTE p_sql; RAISE EXCEPTION 'TEST_UNEXPECTED_SUCCESS';
 EXCEPTION WHEN OTHERS THEN GET STACKED DIAGNOSTICS msg=MESSAGE_TEXT; END;
 PERFORM pg_temp.check_cancel(p_test,msg<>'TEST_UNEXPECTED_SUCCESS' AND position(p_message in msg)>0,msg);
END $$$sql_2_8$;
  v_step:='06_test_cancellations.sql: команда 9';
  EXECUTE $sql_2_9$SELECT pg_temp.check_cancel('01. Возврат 50%',calculate_refund(16,'CANCELLED_CLIENT','2026-12-09 08:00+03')=30000)$sql_2_9$;
  v_step:='06_test_cancellations.sql: команда 10';
  EXECUTE $sql_2_10$SELECT pg_temp.check_cancel('02. Ровно 24 часа: 25%',calculate_refund(16,'CANCELLED_CLIENT','2026-12-09 09:00+03')=15000)$sql_2_10$;
  v_step:='06_test_cancellations.sql: команда 11';
  EXECUTE $sql_2_11$SELECT pg_temp.check_cancel('03. Менее 24 часов: 25%',calculate_refund(16,'CANCELLED_CLIENT','2026-12-09 10:00+03')=15000)$sql_2_11$;
  v_step:='06_test_cancellations.sql: команда 12';
  EXECUTE $sql_2_12$SELECT pg_temp.check_cancel('04. Агентство: 100%',calculate_refund(16,'CANCELLED_AGENCY',contour_now())=60000)$sql_2_12$;
  v_step:='06_test_cancellations.sql: команда 13';
  EXECUTE $sql_2_13$SELECT pg_temp.check_cancel('05. Неоплата: 0%',calculate_refund(13,'CANCELLED_NONPAYMENT',contour_now())=0)$sql_2_13$;
  v_step:='06_test_cancellations.sql: команда 14';
  EXECUTE $sql_2_14$SELECT pg_temp.reject_cancel('06. Неизвестная бронь','SELECT calculate_refund(-999,''CANCELLED_CLIENT'',contour_now())','Бронь не найдена')$sql_2_14$;
  v_step:='06_test_cancellations.sql: команда 15';
  EXECUTE $sql_2_15$SELECT pg_temp.reject_cancel('07. Отмена после начала','SELECT calculate_refund(16,''CANCELLED_CLIENT'',''2026-12-10 09:00+03'')','Тур уже начался')$sql_2_15$;
  v_step:='06_test_cancellations.sql: команда 16';
  EXECUTE $sql_2_16$SELECT pg_temp.check_cancel('08. Список просрочек',(SELECT array_agg(booking_id ORDER BY booking_id) FROM get_overdue_bookings(contour_now()))=ARRAY[4,7,13])$sql_2_16$;
  v_step:='06_test_cancellations.sql: команда 17';
  EXECUTE $sql_2_17$DO $$ DECLARE n bigint; seats bigint; pid integer; BEGIN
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
END $$$sql_2_17$;
  SELECT count(*),count(*) FILTER(WHERE result='PASS'),count(*) FILTER(WHERE result='FAIL'),count(DISTINCT test),coalesce(jsonb_agg(to_jsonb(r) ORDER BY test),'[]'::jsonb)
  INTO v_total,v_pass,v_fail,v_distinct,v_details FROM cancellation_results r;
  RAISE EXCEPTION 'GROUP_FINISHED_ROLLBACK' USING ERRCODE='P8802';
 EXCEPTION WHEN OTHERS THEN
  GET STACKED DIAGNOSTICS v_code=RETURNED_SQLSTATE,v_msg=MESSAGE_TEXT,v_context=PG_EXCEPTION_CONTEXT;
  IF v_code<>'P8802' THEN
   v_err:=v_err+1;
   INSERT INTO ct_all_diagnostics VALUES('02. Отмены и возвраты',v_step,v_code,v_msg,v_context);
  END IF;
 END;
 INSERT INTO ct_all_summary VALUES('02. Отмены и возвраты',32,v_total,v_pass,v_fail,greatest(32-v_total,0),v_err,
 CASE WHEN v_total=32 AND v_distinct=32 AND v_pass=32 AND v_fail=0 AND v_err=0 THEN 'PASS' ELSE 'FAIL' END);
 INSERT INTO ct_all_details SELECT '02. Отмены и возвраты',x.test,x.result,x.detail FROM jsonb_to_recordset(v_details) AS x(test text,result text,detail text);
 INSERT INTO ct_all_diagnostics SELECT '02. Отмены и возвраты',x.step,x.sqlstate_code,x.message,x.context FROM jsonb_to_recordset(v_diagnostics) AS x(step text,sqlstate_code text,message text,context text);
END $suite_2$;

DO $suite_3$
DECLARE v_total integer:=0; v_pass integer:=0; v_fail integer:=0; v_distinct integer:=0; v_err integer:=0;
 v_details jsonb:='[]'; v_diagnostics jsonb:='[]'; v_step text:='Подготовка'; v_code text; v_msg text; v_context text;
BEGIN
 BEGIN
  v_step:='06_test_tours.sql: команда 1';
  EXECUTE $sql_3_1$SET LOCAL search_path=public$sql_3_1$;
  v_step:='06_test_tours.sql: команда 2';
  EXECUTE $sql_3_2$SET LOCAL TIME ZONE 'Europe/Moscow'$sql_3_2$;
  v_step:='06_test_tours.sql: команда 3';
  EXECUTE $sql_3_3$SELECT set_config('contour.test_now','2026-11-30 12:00:00+03',true)$sql_3_3$;
  v_step:='06_test_tours.sql: команда 4';
  EXECUTE $sql_3_4$SELECT set_config('contour.actor_id','10',true)$sql_3_4$;
  v_step:='06_test_tours.sql: команда 5';
  EXECUTE $sql_3_5$DROP TABLE IF EXISTS pg_temp.tour_results$sql_3_5$;
  v_step:='06_test_tours.sql: команда 6';
  EXECUTE $sql_3_6$DROP TABLE IF EXISTS pg_temp.tour_diagnostics$sql_3_6$;
  v_step:='06_test_tours.sql: команда 7';
  EXECUTE $sql_3_7$CREATE TEMP TABLE tour_results(test text,result text,detail text) ON COMMIT DROP$sql_3_7$;
  v_step:='06_test_tours.sql: команда 8';
  EXECUTE $sql_3_8$CREATE TEMP TABLE tour_diagnostics(step text, sqlstate_code text, message text, context text) ON COMMIT DROP$sql_3_8$;
  v_step:='06_test_tours.sql: команда 9';
  EXECUTE $sql_3_9$CREATE OR REPLACE FUNCTION pg_temp.check_tour(p_test text,p_ok boolean,p_detail text DEFAULT '') RETURNS void LANGUAGE plpgsql AS $$ BEGIN INSERT INTO tour_results VALUES(p_test,CASE WHEN p_ok IS TRUE THEN 'PASS' ELSE 'FAIL' END,p_detail); END $$$sql_3_9$;
  v_step:='06_test_tours.sql: команда 10';
  EXECUTE $sql_3_10$CREATE OR REPLACE FUNCTION pg_temp.reject_tour(p_test text,p_sql text,p_message text) RETURNS void LANGUAGE plpgsql AS $$
DECLARE msg text;
BEGIN
 BEGIN EXECUTE p_sql; RAISE EXCEPTION 'TEST_UNEXPECTED_SUCCESS';
 EXCEPTION WHEN OTHERS THEN GET STACKED DIAGNOSTICS msg=MESSAGE_TEXT; END;
 PERFORM pg_temp.check_tour(p_test,msg<>'TEST_UNEXPECTED_SUCCESS' AND position(p_message in msg)>0,msg);
END $$$sql_3_10$;
  v_step:='06_test_tours.sql: команда 11';
  EXECUTE $sql_3_11$DO $runner$
DECLARE v_state text; v_msg text; v_context text; v_step text;
BEGIN
 v_step := '01. Черновик без гида';
 BEGIN
 PERFORM pg_temp.check_tour('01. Черновик без гида', (SELECT has_route AND NOT has_guide FROM get_tour_readiness(14)));
 EXCEPTION WHEN OTHERS THEN
  GET STACKED DIAGNOSTICS v_state=RETURNED_SQLSTATE, v_msg=MESSAGE_TEXT, v_context=PG_EXCEPTION_CONTEXT;
  INSERT INTO tour_diagnostics VALUES(v_step,v_state,v_msg,v_context);
  RETURN;
 END;
 v_step := '02. Неизвестный тур';
 BEGIN
 PERFORM pg_temp.reject_tour('02. Неизвестный тур','SELECT * FROM get_tour_readiness(-999)','Тур не найден');
 EXCEPTION WHEN OTHERS THEN
  GET STACKED DIAGNOSTICS v_state=RETURNED_SQLSTATE, v_msg=MESSAGE_TEXT, v_context=PG_EXCEPTION_CONTEXT;
  INSERT INTO tour_diagnostics VALUES(v_step,v_state,v_msg,v_context);
  RETURN;
 END;
 v_step := '03. Открытие без гида';
 BEGIN
 PERFORM pg_temp.reject_tour('03. Открытие без гида','CALL open_tour(14)','Тур не готов к открытию');
 EXCEPTION WHEN OTHERS THEN
  GET STACKED DIAGNOSTICS v_state=RETURNED_SQLSTATE, v_msg=MESSAGE_TEXT, v_context=PG_EXCEPTION_CONTEXT;
  INSERT INTO tour_diagnostics VALUES(v_step,v_state,v_msg,v_context);
  RETURN;
 END;
 v_step := '04. Менеджер вместо гида';
 BEGIN
 PERFORM pg_temp.reject_tour('04. Менеджер вместо гида','CALL assign_guide(14,1)','не является активным гидом');
 EXCEPTION WHEN OTHERS THEN
  GET STACKED DIAGNOSTICS v_state=RETURNED_SQLSTATE, v_msg=MESSAGE_TEXT, v_context=PG_EXCEPTION_CONTEXT;
  INSERT INTO tour_diagnostics VALUES(v_step,v_state,v_msg,v_context);
  RETURN;
 END;
 v_step := '05. Пересечение расписания';
 BEGIN
 PERFORM pg_temp.check_tour('05. Пересечение расписания',guide_has_conflict(6,14,'2026-12-07 10:00+03','2026-12-08 10:00+03'));
 EXCEPTION WHEN OTHERS THEN
  GET STACKED DIAGNOSTICS v_state=RETURNED_SQLSTATE, v_msg=MESSAGE_TEXT, v_context=PG_EXCEPTION_CONTEXT;
  INSERT INTO tour_diagnostics VALUES(v_step,v_state,v_msg,v_context);
  RETURN;
 END;
 v_step := '06. Соприкосновение интервалов допустимо';
 BEGIN
 PERFORM pg_temp.check_tour('06. Соприкосновение интервалов допустимо',NOT guide_has_conflict(6,14,'2026-12-13 18:00+03','2026-12-14 10:00+03'));
 EXCEPTION WHEN OTHERS THEN
  GET STACKED DIAGNOSTICS v_state=RETURNED_SQLSTATE, v_msg=MESSAGE_TEXT, v_context=PG_EXCEPTION_CONTEXT;
  INSERT INTO tour_diagnostics VALUES(v_step,v_state,v_msg,v_context);
  RETURN;
 END;
 v_step := 'CALL assign_guide(14,6)';
 BEGIN
 CALL assign_guide(14,6);
 EXCEPTION WHEN OTHERS THEN
  GET STACKED DIAGNOSTICS v_state=RETURNED_SQLSTATE, v_msg=MESSAGE_TEXT, v_context=PG_EXCEPTION_CONTEXT;
  INSERT INTO tour_diagnostics VALUES(v_step,v_state,v_msg,v_context);
  RETURN;
 END;
 v_step := '07. Назначение и аудит';
 BEGIN
 PERFORM pg_temp.check_tour('07. Назначение и аудит',EXISTS(SELECT 1 FROM tour_guides WHERE tour_id=14 AND employee_id=6 AND assigned_at=contour_now()) AND EXISTS(SELECT 1 FROM audit_logs WHERE entity_type='TourGuide' AND action_type='INSERT' AND actor_account_id=10 AND new_data->>'tour_id'='14' AND new_data->>'employee_id'='6'));
 EXCEPTION WHEN OTHERS THEN
  GET STACKED DIAGNOSTICS v_state=RETURNED_SQLSTATE, v_msg=MESSAGE_TEXT, v_context=PG_EXCEPTION_CONTEXT;
  INSERT INTO tour_diagnostics VALUES(v_step,v_state,v_msg,v_context);
  RETURN;
 END;
 v_step := 'CALL open_tour(14)';
 BEGIN
 CALL open_tour(14);
 EXCEPTION WHEN OTHERS THEN
  GET STACKED DIAGNOSTICS v_state=RETURNED_SQLSTATE, v_msg=MESSAGE_TEXT, v_context=PG_EXCEPTION_CONTEXT;
  INSERT INTO tour_diagnostics VALUES(v_step,v_state,v_msg,v_context);
  RETURN;
 END;
 v_step := '08. Открытие тура';
 BEGIN
 PERFORM pg_temp.check_tour('08. Открытие тура',(SELECT status FROM tours WHERE tour_id=14)='OPEN');
 EXCEPTION WHEN OTHERS THEN
  GET STACKED DIAGNOSTICS v_state=RETURNED_SQLSTATE, v_msg=MESSAGE_TEXT, v_context=PG_EXCEPTION_CONTEXT;
  INSERT INTO tour_diagnostics VALUES(v_step,v_state,v_msg,v_context);
  RETURN;
 END;
 v_step := '09. Последний гид';
 BEGIN
 PERFORM pg_temp.reject_tour('09. Последний гид','CALL unassign_guide(14,6)','последнего гида');
 EXCEPTION WHEN OTHERS THEN
  GET STACKED DIAGNOSTICS v_state=RETURNED_SQLSTATE, v_msg=MESSAGE_TEXT, v_context=PG_EXCEPTION_CONTEXT;
  INSERT INTO tour_diagnostics VALUES(v_step,v_state,v_msg,v_context);
  RETURN;
 END;
 v_step := 'CALL assign_guide(14,7)';
 BEGIN
 CALL assign_guide(14,7);
 EXCEPTION WHEN OTHERS THEN
  GET STACKED DIAGNOSTICS v_state=RETURNED_SQLSTATE, v_msg=MESSAGE_TEXT, v_context=PG_EXCEPTION_CONTEXT;
  INSERT INTO tour_diagnostics VALUES(v_step,v_state,v_msg,v_context);
  RETURN;
 END;
 v_step := 'CALL unassign_guide(14,6)';
 BEGIN
 CALL unassign_guide(14,6);
 EXCEPTION WHEN OTHERS THEN
  GET STACKED DIAGNOSTICS v_state=RETURNED_SQLSTATE, v_msg=MESSAGE_TEXT, v_context=PG_EXCEPTION_CONTEXT;
  INSERT INTO tour_diagnostics VALUES(v_step,v_state,v_msg,v_context);
  RETURN;
 END;
 v_step := '10. Снятие дополнительного гида';
 BEGIN
 PERFORM pg_temp.check_tour('10. Снятие дополнительного гида',NOT EXISTS(SELECT 1 FROM tour_guides WHERE tour_id=14 AND employee_id=6) AND EXISTS(SELECT 1 FROM tour_guides WHERE tour_id=14 AND employee_id=7));
 EXCEPTION WHEN OTHERS THEN
  GET STACKED DIAGNOSTICS v_state=RETURNED_SQLSTATE, v_msg=MESSAGE_TEXT, v_context=PG_EXCEPTION_CONTEXT;
  INSERT INTO tour_diagnostics VALUES(v_step,v_state,v_msg,v_context);
  RETURN;
 END;
 v_step := 'Блок 11–27';
 BEGIN
 DECLARE tid integer; cid integer; overlap_id integer; n bigint; BEGIN
 INSERT INTO tours(name,country,category,start_at,end_at,capacity,price_per_person) VALUES('Тестовый тур','Россия','EXCURSION','2026-12-02 09:00+03','2026-12-03 18:00+03',10,10000) RETURNING tour_id INTO tid;
 PERFORM pg_temp.check_tour('11. Создание черновика',(SELECT status FROM tours WHERE tour_id=tid)='DRAFT');
 CALL assign_guide(tid,6);
 PERFORM pg_temp.reject_tour('12. Открытие без маршрута',format('CALL open_tour(%s)',tid),'Тур не готов к открытию');
 INSERT INTO tour_cities(tour_id,city_name,visit_order) VALUES(tid,'Тестовый город',1) RETURNING tour_city_id INTO cid;
 INSERT INTO hotels(tour_city_id,name,address,check_in_date,check_out_date) VALUES(cid,'Тест','Тест','2026-12-02','2026-12-03');
 INSERT INTO excursions(tour_city_id,name,start_at,end_at) VALUES(cid,'Тест','2026-12-02 10:00+03','2026-12-02 12:00+03');
 INSERT INTO transfers(tour_id,transport_type,departure_point,arrival_point,departure_at,arrival_at) VALUES(tid,'Автобус','А','Б','2026-12-02 09:00+03','2026-12-02 10:00+03');
 PERFORM pg_temp.check_tour('13. Корректные элементы маршрута',EXISTS(SELECT 1 FROM hotels WHERE tour_city_id=cid) AND EXISTS(SELECT 1 FROM excursions WHERE tour_city_id=cid) AND EXISTS(SELECT 1 FROM transfers WHERE tour_id=tid));
 PERFORM pg_temp.reject_tour('14. Отель вне периода',format('UPDATE hotels SET check_in_date=''2026-12-01'' WHERE tour_city_id=%s',cid),'Маршрут выходит');
 PERFORM pg_temp.reject_tour('15. Экскурсия вне периода',format('UPDATE excursions SET end_at=''2026-12-04 10:00+03'' WHERE tour_city_id=%s',cid),'Маршрут выходит');
 PERFORM pg_temp.reject_tour('16. Трансфер вне периода',format('UPDATE transfers SET departure_at=''2026-12-01 09:00+03'' WHERE tour_id=%s',tid),'Маршрут выходит');
 PERFORM pg_temp.reject_tour('17. Изменение дат нарушает маршрут',format('UPDATE tours SET start_at=''2026-12-02 11:00+03'' WHERE tour_id=%s',tid),'Маршрут выходит');
 PERFORM pg_temp.reject_tour('18. Изменение дат нарушает расписание',format('UPDATE tours SET end_at=''2026-12-08 10:00+03'' WHERE tour_id=%s',tid),'Пересечение назначений');
 INSERT INTO tours(name,country,category,start_at,end_at,capacity,price_per_person) VALUES('Пересечение','Россия','EXCURSION','2026-12-08 09:00+03','2026-12-09 18:00+03',10,10000) RETURNING tour_id INTO overlap_id;
 PERFORM pg_temp.reject_tour('19. Пересекающееся назначение',format('CALL assign_guide(%s,6)',overlap_id),'Пересечение назначений');
 CALL open_tour(tid);
 PERFORM pg_temp.reject_tour('20. Последний город',format('DELETE FROM tour_cities WHERE tour_city_id=%s',cid),'последний город');
 PERFORM set_config('contour.actor_id','1',true);
 PERFORM pg_temp.reject_tour('21. Менеджер не управляет маршрутами',format('UPDATE tour_cities SET city_name=''X'' WHERE tour_city_id=%s',cid),'Нет полномочий');
 PERFORM set_config('contour.actor_id','',true);
 PERFORM pg_temp.reject_tour('22. Нельзя начать раньше срока',format('CALL start_tour(%s)',tid),'Тур не готов к началу');
 PERFORM set_config('contour.test_now','2026-12-02 09:00+03',true);
 CALL start_tour(tid);
 PERFORM pg_temp.check_tour('23. Начало без минимального числа участников',(SELECT status FROM tours WHERE tour_id=tid)='IN_PROGRESS');
 PERFORM pg_temp.reject_tour('24. Нельзя завершить раньше срока',format('CALL complete_tour(%s)',tid),'Тур ещё не завершился');
 PERFORM set_config('contour.test_now','2026-12-04 18:00+03',true);
 CALL process_tour_lifecycle();
 PERFORM pg_temp.check_tour('25. Завершение тура и оплаченных броней',(SELECT status FROM tours WHERE tour_id=tid)='COMPLETED' AND (SELECT status FROM tours WHERE tour_id=3)='COMPLETED' AND (SELECT count(*) FROM bookings WHERE booking_id IN (14,15) AND status='COMPLETED')=2);
 PERFORM pg_temp.check_tour('26. Системный аудит завершения',EXISTS(SELECT 1 FROM audit_logs WHERE entity_type='Tour' AND entity_id=3 AND actor_account_id IS NULL AND new_data->>'status'='COMPLETED') AND (SELECT count(*) FROM audit_logs WHERE entity_type='Booking' AND entity_id IN (14,15) AND actor_account_id IS NULL AND new_data->>'status'='COMPLETED')=2);
 SELECT count(*) INTO n FROM audit_logs;
 CALL process_tour_lifecycle();
 PERFORM pg_temp.check_tour('27. Повторный запуск без изменений',(SELECT count(*) FROM audit_logs)=n);
END;
 EXCEPTION WHEN OTHERS THEN
  GET STACKED DIAGNOSTICS v_state=RETURNED_SQLSTATE, v_msg=MESSAGE_TEXT, v_context=PG_EXCEPTION_CONTEXT;
  INSERT INTO tour_diagnostics VALUES(v_step,v_state,v_msg,v_context);
  RETURN;
 END;
 v_step := 'Блок 28–30';
 BEGIN
 DECLARE n bigint; BEGIN
 PERFORM set_config('contour.actor_id','1',true);
 DELETE FROM tourists WHERE tourist_id=(SELECT min(tourist_id) FROM tourists WHERE booking_id=16);
 PERFORM set_config('contour.actor_id','',true);
 PERFORM set_config('contour.test_now','2026-12-10 09:00+03',true);
 SELECT count(*) INTO n FROM audit_logs;
 PERFORM pg_temp.reject_tour('28. Неполный список туристов','CALL start_tour(6)','Тур не готов к началу');
 PERFORM pg_temp.check_tour('29. Оплаченная бронь и аудит сохранены',(SELECT status FROM tours WHERE tour_id=6)='OPEN' AND (SELECT status FROM bookings WHERE booking_id=16)='PAID' AND (SELECT count(*) FROM audit_logs)=n);
 CALL process_tour_lifecycle();
 PERFORM pg_temp.check_tour('30. Планировщик не запускает неготовый тур',(SELECT status FROM tours WHERE tour_id=6)='OPEN');
END;
 EXCEPTION WHEN OTHERS THEN
  GET STACKED DIAGNOSTICS v_state=RETURNED_SQLSTATE, v_msg=MESSAGE_TEXT, v_context=PG_EXCEPTION_CONTEXT;
  INSERT INTO tour_diagnostics VALUES(v_step,v_state,v_msg,v_context);
  RETURN;
 END;
END $runner$$sql_3_11$;
  SELECT count(*),count(*) FILTER(WHERE result='PASS'),count(*) FILTER(WHERE result='FAIL'),count(DISTINCT test),coalesce(jsonb_agg(to_jsonb(r) ORDER BY test),'[]'::jsonb)
  INTO v_total,v_pass,v_fail,v_distinct,v_details FROM tour_results r;
  SELECT count(*),coalesce(jsonb_agg(to_jsonb(d)),'[]'::jsonb) INTO v_err,v_diagnostics FROM tour_diagnostics d;
  RAISE EXCEPTION 'GROUP_FINISHED_ROLLBACK' USING ERRCODE='P8802';
 EXCEPTION WHEN OTHERS THEN
  GET STACKED DIAGNOSTICS v_code=RETURNED_SQLSTATE,v_msg=MESSAGE_TEXT,v_context=PG_EXCEPTION_CONTEXT;
  IF v_code<>'P8802' THEN
   v_err:=v_err+1;
   INSERT INTO ct_all_diagnostics VALUES('03. Туры и гиды',v_step,v_code,v_msg,v_context);
  END IF;
 END;
 INSERT INTO ct_all_summary VALUES('03. Туры и гиды',30,v_total,v_pass,v_fail,greatest(30-v_total,0),v_err,
 CASE WHEN v_total=30 AND v_distinct=30 AND v_pass=30 AND v_fail=0 AND v_err=0 THEN 'PASS' ELSE 'FAIL' END);
 INSERT INTO ct_all_details SELECT '03. Туры и гиды',x.test,x.result,x.detail FROM jsonb_to_recordset(v_details) AS x(test text,result text,detail text);
 INSERT INTO ct_all_diagnostics SELECT '03. Туры и гиды',x.step,x.sqlstate_code,x.message,x.context FROM jsonb_to_recordset(v_diagnostics) AS x(step text,sqlstate_code text,message text,context text);
END $suite_3$;

DO $suite_4$
DECLARE v_total integer:=0; v_pass integer:=0; v_fail integer:=0; v_distinct integer:=0; v_err integer:=0;
 v_details jsonb:='[]'; v_diagnostics jsonb:='[]'; v_step text:='Подготовка'; v_code text; v_msg text; v_context text;
BEGIN
 BEGIN
  v_step:='06_test_final.sql: команда 1';
  EXECUTE $sql_4_1$SET LOCAL search_path=public$sql_4_1$;
  v_step:='06_test_final.sql: команда 2';
  EXECUTE $sql_4_2$SET LOCAL TIME ZONE 'Europe/Moscow'$sql_4_2$;
  v_step:='06_test_final.sql: команда 3';
  EXECUTE $sql_4_3$SELECT set_config('contour.test_now','2026-11-30 12:00:00+03',true)$sql_4_3$;
  v_step:='06_test_final.sql: команда 4';
  EXECUTE $sql_4_4$DROP TABLE IF EXISTS pg_temp.final_results$sql_4_4$;
  v_step:='06_test_final.sql: команда 5';
  EXECUTE $sql_4_5$CREATE TEMP TABLE final_results(test text,result text,detail text) ON COMMIT DROP$sql_4_5$;
  v_step:='06_test_final.sql: команда 6';
  EXECUTE $sql_4_6$CREATE OR REPLACE FUNCTION pg_temp.run_final(p_test text,p_actor text,p_sql text,p_error text DEFAULT NULL) RETURNS void LANGUAGE plpgsql AS $runner$
DECLARE ok boolean:=false; msg text; code_value text; matched boolean;
BEGIN
 BEGIN
  PERFORM set_config('contour.actor_id',p_actor,true);
  IF p_error IS NOT NULL THEN EXECUTE p_sql; ELSE EXECUTE p_sql INTO ok; END IF;
  RAISE EXCEPTION 'TEST_FINISHED_ROLLBACK' USING ERRCODE='P8801';
 EXCEPTION WHEN OTHERS THEN
  GET STACKED DIAGNOSTICS msg=MESSAGE_TEXT,code_value=RETURNED_SQLSTATE;
  matched:=CASE WHEN p_error IS NULL THEN code_value='P8801' AND ok IS TRUE ELSE code_value<>'P8801' AND position(p_error in msg)>0 END;
 END;
 INSERT INTO final_results VALUES(p_test,CASE WHEN matched IS TRUE THEN 'PASS' ELSE 'FAIL' END,CASE WHEN code_value='P8801' AND matched THEN 'Условие подтверждено, изменения откачены' ELSE code_value||': '||msg END);
END $runner$$sql_4_6$;
  v_step:='06_test_final.sql: команда 7';
  EXECUTE $sql_4_7$CREATE OR REPLACE FUNCTION pg_temp.case_client() RETURNS boolean LANGUAGE plpgsql AS $$
DECLARE id integer; n bigint;
BEGIN
 SELECT count(*) INTO n FROM audit_logs;
 INSERT INTO clients(last_name,first_name,phone) VALUES('Тест','Клиент','000') RETURNING client_id INTO id;
 UPDATE clients SET phone='111' WHERE client_id=id;
 RETURN (SELECT phone FROM clients WHERE client_id=id)='111' AND (SELECT count(*) FROM audit_logs WHERE entity_type='Client' AND entity_id=id AND actor_account_id=1)=2 AND (SELECT count(*) FROM audit_logs)=n+2;
END $$$sql_4_7$;
  v_step:='06_test_final.sql: команда 8';
  EXECUTE $sql_4_8$CREATE OR REPLACE FUNCTION pg_temp.case_application() RETURNS boolean LANGUAGE plpgsql AS $$
DECLARE id integer; n bigint;
BEGIN
 SELECT count(*) INTO n FROM audit_logs;
 INSERT INTO applications(client_id,manager_id,preferred_country,desired_start_date,desired_end_date,tourists_count,max_budget) VALUES(1,1,'Италия','2026-12-20','2027-01-05',2,210000) RETURNING application_id INTO id;
 IF get_application_status(id)<>'NEW' THEN RETURN false; END IF;
 CALL close_application(id);
 RETURN get_application_status(id)='CLOSED' AND (SELECT count(*) FROM audit_logs)=n+2;
END $$$sql_4_8$;
  v_step:='06_test_final.sql: команда 9';
  EXECUTE $sql_4_9$CREATE OR REPLACE FUNCTION pg_temp.case_tourist() RETURNS boolean LANGUAGE plpgsql AS $$
DECLARE id integer; bid integer; n bigint;
BEGIN
 CALL create_booking(31,8,2,bid);
 SELECT count(*) INTO n FROM audit_logs;
 INSERT INTO tourists(booking_id,last_name,first_name,birth_date,passport_country,passport_number,passport_issue_date) VALUES(bid,'Тест','Турист','1990-01-01','Россия','DEMO-NEW','2020-01-01') RETURNING tourist_id INTO id;
 UPDATE tourists SET passport_number='DEMO-CHANGED' WHERE tourist_id=id;
 RETURN (SELECT passport_number FROM tourists WHERE tourist_id=id)='DEMO-CHANGED' AND (SELECT count(*) FROM audit_logs WHERE entity_type='Tourist' AND entity_id=id AND actor_account_id=1)=2 AND (SELECT count(*) FROM audit_logs)=n+2
 AND NOT EXISTS(SELECT 1 FROM audit_logs WHERE entity_type='Tourist' AND entity_id=id AND (coalesce(old_data,'{}') ?| ARRAY['passport_number','passport_country','passport_series','passport_issue_date','passport_expiry_date','birth_date'] OR coalesce(new_data,'{}') ?| ARRAY['passport_number','passport_country','passport_series','passport_issue_date','passport_expiry_date','birth_date']));
END $$$sql_4_9$;
  v_step:='06_test_final.sql: команда 10';
  EXECUTE $sql_4_10$CREATE OR REPLACE FUNCTION pg_temp.case_account() RETURNS boolean LANGUAGE plpgsql AS $$
DECLARE eid integer; aid integer; ph varchar; n bigint;
BEGIN
 SELECT password_hash INTO ph FROM accounts WHERE account_id=4;
 SELECT count(*) INTO n FROM audit_logs;
 INSERT INTO employees(last_name,first_name) VALUES('Тест','Сотрудник') RETURNING employee_id INTO eid;
 INSERT INTO accounts(employee_id,role_id,username,password_hash) VALUES(eid,2,'test_final_account',ph) RETURNING account_id INTO aid;
 CALL change_account_role(aid,'GUIDE'); CALL block_account(aid);
 RETURN EXISTS(SELECT 1 FROM accounts WHERE account_id=aid AND role_id=3 AND NOT is_active) AND (SELECT count(*) FROM audit_logs)=n+4 AND NOT EXISTS(SELECT 1 FROM audit_logs WHERE entity_type='Account' AND entity_id=aid AND (coalesce(old_data,'{}') ? 'password_hash' OR coalesce(new_data,'{}') ? 'password_hash'));
END $$$sql_4_10$;
  v_step:='06_test_final.sql: команда 11';
  EXECUTE $sql_4_11$CREATE OR REPLACE FUNCTION pg_temp.case_auth() RETURNS boolean LANGUAGE plpgsql AS $$
DECLARE n bigint;
BEGIN
 SELECT count(*) INTO n FROM audit_logs; CALL log_auth_event('LOGIN'); CALL log_auth_event('LOGOUT');
 RETURN (SELECT count(*) FROM audit_logs)=n+2 AND (SELECT count(*) FROM audit_logs WHERE actor_account_id=1 AND entity_type='Account' AND action_type IN ('LOGIN','LOGOUT') AND created_at=contour_now())>=2;
END $$$sql_4_11$;
  v_step:='06_test_final.sql: команда 12';
  EXECUTE $sql_4_12$CREATE OR REPLACE FUNCTION pg_temp.case_integration() RETURNS boolean LANGUAGE plpgsql AS $$
DECLARE bid integer; pid integer; rid integer; before_seats bigint; n bigint;
BEGIN
 SELECT count(*) INTO n FROM audit_logs; before_seats:=get_available_seats(8);
 CALL create_booking(31,8,2,bid);
 INSERT INTO tourists(booking_id,last_name,first_name,birth_date,passport_country,passport_number,passport_issue_date) VALUES(bid,'Тест','Первый','1990-01-01','Россия','INT-1','2020-01-01'),(bid,'Тест','Второй','1991-01-01','Россия','INT-2','2020-01-01');
 IF get_application_status(31)<>'PROCESSED' OR get_available_seats(8)<>before_seats-2 THEN RETURN false; END IF;
 PERFORM set_config('contour.actor_id','4',true); CALL register_payment(bid,90000,pid); CALL register_payment(bid,90000,pid);
 IF (SELECT status FROM bookings WHERE booking_id=bid)<>'PAID' OR get_remaining_amount(bid)<>0 THEN RETURN false; END IF;
 PERFORM set_config('contour.actor_id','1',true); CALL cancel_booking(bid);
 SELECT payment_id INTO rid FROM payments WHERE booking_id=bid AND operation_type='REFUND';
 IF NOT EXISTS(SELECT 1 FROM payments WHERE payment_id=rid AND amount=90000 AND confirmed_at IS NULL) OR get_available_seats(8)<>before_seats THEN RETURN false; END IF;
 PERFORM set_config('contour.actor_id','4',true); CALL confirm_refund(rid);
 RETURN EXISTS(SELECT 1 FROM payments WHERE payment_id=rid AND confirmed_at IS NOT NULL) AND (SELECT count(*) FROM audit_logs)=n+10 AND (SELECT count(*) FROM get_booking_history(bid))=10;
END $$$sql_4_12$;
  v_step:='06_test_final.sql: команда 13';
  EXECUTE $sql_4_13$CREATE OR REPLACE FUNCTION pg_temp.case_missed_tour() RETURNS boolean LANGUAGE plpgsql AS $$
DECLARE n bigint;
BEGIN
 -- Tour 6 has not actually started; demonstrate administrator confirmation after the scheduled start.
 PERFORM set_config('contour.test_now','2026-12-10 10:00+03',true);
 SELECT count(*) INTO n FROM audit_logs;
 CALL cancel_unstarted_tour(6,true);
 RETURN (SELECT status FROM tours WHERE tour_id=6)='CANCELLED' AND (SELECT status FROM bookings WHERE booking_id=16)='CANCELLED_AGENCY'
 AND EXISTS(SELECT 1 FROM payments WHERE booking_id=16 AND operation_type='REFUND' AND amount=60000 AND confirmed_at IS NULL)
 AND (SELECT count(*) FROM audit_logs)>n;
END $$$sql_4_13$;
  v_step:='06_test_final.sql: команда 14';
  EXECUTE $sql_4_14$DO $tests$
BEGIN
 PERFORM pg_temp.run_final('01. Создание клиента, изменение и аудит','1',$case$SELECT pg_temp.case_client()$case$);
 PERFORM pg_temp.run_final('02. Бухгалтер не меняет клиента','4',$case$UPDATE clients SET phone='123' WHERE client_id=1$case$,'Нет полномочий');
 PERFORM pg_temp.run_final('03. Удаление клиента запрещено','1',$case$DELETE FROM clients WHERE client_id=1$case$,'Удаление исторически');
 PERFORM pg_temp.run_final('04. Создание и закрытие заявки','1',$case$SELECT pg_temp.case_application()$case$);
 PERFORM pg_temp.run_final('05. Новая заявка','1',$case$SELECT get_application_status(31)='NEW'$case$);
 PERFORM pg_temp.run_final('06. Обработанная заявка','1',$case$SELECT get_application_status(1)='PROCESSED'$case$);
 PERFORM pg_temp.run_final('07. Закрытая заявка','1',$case$SELECT get_application_status(37)='CLOSED'$case$);
 PERFORM pg_temp.run_final('08. Неизвестная заявка','1',$case$SELECT get_application_status(-999) IS NULL$case$);
 PERFORM pg_temp.run_final('09. Ответственный не менеджер','1',$case$UPDATE applications SET manager_id=6 WHERE application_id=31$case$,'активным менеджером');
 PERFORM pg_temp.run_final('10. Обработанная заявка неизменяема','1',$case$UPDATE applications SET tourists_count=3 WHERE application_id=1$case$,'неизменяема');
 PERFORM pg_temp.run_final('11. Нельзя закрыть обработанную заявку','1',$case$CALL close_application(1)$case$,'недоступна для закрытия');
 PERFORM pg_temp.run_final('12. Нельзя повторно закрыть заявку','1',$case$CALL close_application(37)$case$,'недоступна для закрытия');
 PERFORM pg_temp.run_final('13. Бухгалтер не закрывает заявку','4',$case$CALL close_application(31)$case$,'Нет полномочий');
 PERFORM pg_temp.run_final('14. Удаление заявки запрещено','1',$case$DELETE FROM applications WHERE application_id=31$case$,'Удаление заявки');
 PERFORM pg_temp.run_final('15. Подбор тура по заявке','1',$case$SELECT count(*)=1 AND min(tour_id)=8 AND min(total_price)=180000 FROM find_matching_tours(31)$case$);
 PERFORM pg_temp.run_final('16. Обработанная заявка не участвует в подборе','1',$case$SELECT NOT EXISTS(SELECT 1 FROM find_matching_tours(1))$case$);
 PERFORM pg_temp.run_final('17. Гид не подбирает туры','6',$case$SELECT * FROM find_matching_tours(31)$case$,'Нет полномочий');
 PERFORM pg_temp.run_final('18. Список новых заявок','1',$case$SELECT count(*)=6 FROM get_new_applications()$case$);
 PERFORM pg_temp.run_final('19. Турист и маскирование паспорта в аудите','1',$case$SELECT pg_temp.case_tourist()$case$);
 PERFORM pg_temp.run_final('20. Лишний турист','1',$case$INSERT INTO tourists(booking_id,last_name,first_name,birth_date,passport_country,passport_number,passport_issue_date) VALUES(16,'Тест','Третий','1990-01-01','Россия','EXTRA','2020-01-01')$case$,'превышает число мест');
 PERFORM pg_temp.run_final('21. Дата рождения в будущем','1',$case$UPDATE tourists SET birth_date='2035-01-01' WHERE tourist_id=31$case$,'Дата рождения или выдачи');
 PERFORM pg_temp.run_final('22. Дата выдачи паспорта в будущем','1',$case$UPDATE tourists SET passport_issue_date='2035-01-01' WHERE tourist_id=31$case$,'Дата рождения или выдачи');
 PERFORM pg_temp.run_final('23. Перенос туриста запрещён','1',$case$UPDATE tourists SET booking_id=17 WHERE tourist_id=31$case$,'Перенос туриста');
 PERFORM pg_temp.run_final('24. Турист завершённого тура защищён','1',$case$UPDATE tourists SET first_name='Тест' WHERE booking_id=21$case$,'Изменение списка туристов недоступно');
 PERFORM pg_temp.run_final('25. Гид не меняет туристов','6',$case$UPDATE tourists SET first_name='Тест' WHERE tourist_id=31$case$,'Нет полномочий');
 PERFORM pg_temp.run_final('26. Создание сотрудника и аккаунта, роль, блокировка, аудит','10',$case$SELECT pg_temp.case_account()$case$);
 PERFORM pg_temp.run_final('27. Нельзя блокировать себя','10',$case$CALL block_account(10)$case$,'Нельзя блокировать себя');
 PERFORM pg_temp.run_final('28. Нельзя блокировать назначенного гида','10',$case$CALL block_account(6)$case$,'действующие назначения');
 PERFORM pg_temp.run_final('29. Нельзя менять роль назначенного гида','10',$case$CALL change_account_role(6,'ACCOUNTANT')$case$,'действующие назначения');
 PERFORM pg_temp.run_final('30. Нельзя блокировать ответственного менеджера','10',$case$CALL block_account(1)$case$,'открытые заявки');
 PERFORM pg_temp.run_final('31. Нельзя удалять аккаунт','10',$case$DELETE FROM accounts WHERE account_id=5$case$,'Удаление аккаунта');
 PERFORM pg_temp.run_final('32. Неизвестная роль','10',$case$CALL change_account_role(4,'UNKNOWN')$case$,'Роль не найдена');
 PERFORM pg_temp.run_final('33. Менеджер не управляет аккаунтами','1',$case$CALL block_account(4)$case$,'Нет полномочий');
 PERFORM pg_temp.run_final('34. Справочник ролей фиксирован','10',$case$UPDATE roles SET name='Тест' WHERE role_id=1$case$,'Справочник ролей фиксирован');
 PERFORM pg_temp.run_final('35. Нельзя удалять исторический тур','10',$case$DELETE FROM tours WHERE tour_id=1$case$,'Удаление тура запрещено');
 PERFORM pg_temp.run_final('36. Нельзя менять идентификатор тура','10',$case$UPDATE tours SET tour_id=-100 WHERE tour_id=14$case$,'Идентификатор объекта неизменяем');
 PERFORM pg_temp.run_final('37. Авторизация и выход в аудите','1',$case$SELECT pg_temp.case_auth()$case$);
 PERFORM pg_temp.run_final('38. Заблокированный аккаунт не журналирует вход','5',$case$CALL log_auth_event('LOGIN')$case$,'Нет полномочий');
 PERFORM pg_temp.run_final('39. Недопустимое событие авторизации','1',$case$CALL log_auth_event('UPDATE')$case$,'Недопустимое событие');
 PERFORM pg_temp.run_final('40. Прямая подделка аудита','1',$case$INSERT INTO audit_logs(actor_account_id,actor_role,action_type,entity_type,entity_id) VALUES(1,'MANAGER','INSERT','Booking',999)$case$,'Прямая запись аудита');
 PERFORM pg_temp.run_final('41. Подделка исполнителя авторизации','1',$case$INSERT INTO audit_logs(actor_account_id,actor_role,action_type,entity_type,entity_id) VALUES(4,'ACCOUNTANT','LOGIN','Account',4)$case$,'Недопустимое событие авторизации');
 PERFORM pg_temp.run_final('42. Защита журнала от TRUNCATE','10',$case$TRUNCATE audit_logs$case$,'журнала запрещено');
 PERFORM pg_temp.run_final('43. Защита платежей от TRUNCATE','10',$case$TRUNCATE payments$case$,'TRUNCATE запрещён');
 PERFORM pg_temp.run_final('44. Финансовая сводка брони 10','4',$case$SELECT total=170000 AND paid=85000 AND remaining=85000 FROM get_booking_finance(10)$case$);
 PERFORM pg_temp.run_final('45. Невыплаченный возврат','4',$case$SELECT count(*)=1 AND sum(amount)=150000 FROM get_pending_refunds()$case$);
 PERFORM pg_temp.run_final('46. История брони из аудита','1',$case$SELECT count(*)=5 FROM get_booking_history(17)$case$);
 PERFORM pg_temp.run_final('47. Гиду недоступна история брони','6',$case$SELECT * FROM get_booking_history(17)$case$,'Нет полномочий');
 PERFORM pg_temp.run_final('48. Гид видит назначенные туры','6',$case$SELECT array_agg(tour_id ORDER BY tour_id)=ARRAY[5,9,13] FROM get_guide_tours()$case$);
 PERFORM pg_temp.run_final('49. Программа назначенного тура','6',$case$SELECT count(*)=7 FROM get_tour_program(5)$case$);
 PERFORM pg_temp.run_final('50. Программа чужого тура запрещена','6',$case$SELECT * FROM get_tour_program(6)$case$,'Тур не назначен');
 PERFORM pg_temp.run_final('51. Список туристов назначенного тура','7',$case$SELECT count(*)=2 AND min(booking_id)=16 AND max(booking_id)=16 FROM get_guide_tourists(6)$case$);
 PERFORM pg_temp.run_final('52. Список туристов чужого тура запрещён','6',$case$SELECT * FROM get_guide_tourists(6)$case$,'Тур не назначен');
 PERFORM pg_temp.run_final('53. Гид не получает финансовую сводку','6',$case$SELECT * FROM get_booking_finance(10)$case$,'Нет полномочий');
 PERFORM pg_temp.run_final('54. Финансовый отчёт за период','4',$case$SELECT sum(net_receipts)=2502500 AND sum(refunds_pending)=150000 FROM get_financial_report('2026-01-01 00:00:00+03','2026-12-01 00:00:00+03')$case$);
 PERFORM pg_temp.run_final('55. Статистика отмен за период','1',$case$SELECT sum(booking_count)=6 AND sum(released_seats)=12 FROM get_cancellation_report('2026-01-01 00:00:00+03','2026-12-01 00:00:00+03')$case$);
 PERFORM pg_temp.run_final('56. Конверсия за период','1',$case$SELECT sum(applications_count)=40 AND sum(booked_count)=30 FROM get_conversion_report('2026-01-01 00:00:00+03','2026-12-01 00:00:00+03')$case$);
 PERFORM pg_temp.run_final('57. Заполненность тура 5','4',$case$SELECT occupied=6 AND free_seats=0 AND occupancy_pct=100 FROM get_occupancy_report('2026-01-01 00:00:00+03','2027-12-31 00:00:00+03') WHERE tour_id=5$case$);
 PERFORM pg_temp.run_final('58. Некорректный период','4',$case$SELECT * FROM get_financial_report('2026-12-01 00:00:00+03','2026-01-01 00:00:00+03')$case$,'Недопустимый период');
 PERFORM pg_temp.run_final('59. Список сотрудников и аккаунтов','10',$case$SELECT count(*)=10 AND count(*) FILTER(WHERE NOT is_active)=1 FROM get_staff_accounts()$case$);
 PERFORM pg_temp.run_final('60. Фильтр общего аудита','10',$case$SELECT count(*)=12 FROM get_audit_log('2026-11-25 00:00+03','2026-12-01 00:00+03','ACCOUNTANT','Booking')$case$);
 PERFORM pg_temp.run_final('61. Полный аудит недоступен менеджеру','1',$case$SELECT * FROM get_audit_log('2026-01-01 00:00:00+03','2026-12-01 00:00:00+03')$case$,'Нет полномочий');
 PERFORM pg_temp.run_final('62. Интеграция: заявка, бронь, туристы, оплата, отмена, возврат, аудит','1',$case$SELECT pg_temp.case_integration()$case$);
 PERFORM pg_temp.run_final('63. Открытый текст вместо хэша запрещён','10',$case$UPDATE accounts SET password_hash='plaintext-demo' WHERE account_id=4$case$,'Требуется хэш пароля');
 PERFORM pg_temp.run_final('64. Отмена несостоявшегося тура требует подтверждения','10',$case$CALL cancel_unstarted_tour(6,false)$case$,'Подтвердите');
 PERFORM pg_temp.run_final('65. Отмена несостоявшегося тура с возвратом','10',$case$SELECT pg_temp.case_missed_tour()$case$);
 PERFORM pg_temp.run_final('66. Перечень просрочек для сотрудника','1',$case$SELECT array_agg(booking_id ORDER BY booking_id)=ARRAY[4,7,13] FROM get_overdue_for_staff()$case$);
 PERFORM pg_temp.run_final('67. Просрочки недоступны гиду','6',$case$SELECT * FROM get_overdue_for_staff()$case$,'Нет полномочий');
END $tests$$sql_4_14$;
  SELECT count(*),count(*) FILTER(WHERE result='PASS'),count(*) FILTER(WHERE result='FAIL'),count(DISTINCT test),coalesce(jsonb_agg(to_jsonb(r) ORDER BY test),'[]'::jsonb)
  INTO v_total,v_pass,v_fail,v_distinct,v_details FROM final_results r;
  RAISE EXCEPTION 'GROUP_FINISHED_ROLLBACK' USING ERRCODE='P8802';
 EXCEPTION WHEN OTHERS THEN
  GET STACKED DIAGNOSTICS v_code=RETURNED_SQLSTATE,v_msg=MESSAGE_TEXT,v_context=PG_EXCEPTION_CONTEXT;
  IF v_code<>'P8802' THEN
   v_err:=v_err+1;
   INSERT INTO ct_all_diagnostics VALUES('04. Заявки, туристы, аккаунты, выборки и интеграция',v_step,v_code,v_msg,v_context);
  END IF;
 END;
 INSERT INTO ct_all_summary VALUES('04. Заявки, туристы, аккаунты, выборки и интеграция',67,v_total,v_pass,v_fail,greatest(67-v_total,0),v_err,
 CASE WHEN v_total=67 AND v_distinct=67 AND v_pass=67 AND v_fail=0 AND v_err=0 THEN 'PASS' ELSE 'FAIL' END);
 INSERT INTO ct_all_details SELECT '04. Заявки, туристы, аккаунты, выборки и интеграция',x.test,x.result,x.detail FROM jsonb_to_recordset(v_details) AS x(test text,result text,detail text);
 INSERT INTO ct_all_diagnostics SELECT '04. Заявки, туристы, аккаунты, выборки и интеграция',x.step,x.sqlstate_code,x.message,x.context FROM jsonb_to_recordset(v_diagnostics) AS x(step text,sqlstate_code text,message text,context text);
END $suite_4$;

-- Check that no test changed any original table (excluding identity counters).
UPDATE ct_baseline SET after_hash=pg_temp.ct_fingerprint(table_name);
SELECT * FROM ct_all_details ORDER BY stage,test;
SELECT * FROM ct_all_diagnostics ORDER BY stage,step;
SELECT table_name,CASE WHEN before_hash=after_hash THEN 'PASS' ELSE 'FAIL' END AS result FROM ct_baseline ORDER BY table_name;
SELECT stage,planned,total,passed,failed,not_completed,execution_errors,result FROM ct_all_summary
UNION ALL SELECT 'ИТОГО',sum(planned)::integer,sum(total)::integer,sum(passed)::integer,sum(failed)::integer,sum(not_completed)::integer,sum(execution_errors)::integer,CASE WHEN count(*)=4 AND bool_and(result='PASS') AND NOT EXISTS(SELECT 1 FROM ct_baseline WHERE before_hash IS DISTINCT FROM after_hash) THEN 'PASS' ELSE 'FAIL' END FROM ct_all_summary
ORDER BY stage;
ROLLBACK;
