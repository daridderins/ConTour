-- ConTour | ПР 8, этап 1. Запускать целиком в исходном наборе ПР 7.
-- Все изменения данных откатываются; последовательности IDENTITY могут иметь пропуски.
BEGIN;
SET LOCAL search_path=public;
SET LOCAL TIME ZONE 'Europe/Moscow';
SELECT set_config('contour.test_now','2026-11-30 12:00:00+03',true);
SELECT set_config('contour.actor_id','1',true);
DROP TABLE IF EXISTS pg_temp.core_results;
CREATE TEMP TABLE core_results(test text, result text, detail text) ON COMMIT DROP;
CREATE OR REPLACE FUNCTION pg_temp.check_core(p_test text,p_ok boolean,p_detail text DEFAULT '') RETURNS void LANGUAGE plpgsql AS $$ BEGIN INSERT INTO core_results VALUES(p_test,CASE WHEN p_ok IS TRUE THEN 'PASS' ELSE 'FAIL' END,p_detail); END $$;
-- Ошибочный сценарий выполняется в под-транзакции. Неожиданный успех также откатывается.
CREATE OR REPLACE FUNCTION pg_temp.reject_core(p_test text,p_sql text,p_message text) RETURNS void LANGUAGE plpgsql AS $$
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
END $$;
SELECT pg_temp.check_core('01. Занято мест',get_occupied_seats(5)=6);
SELECT pg_temp.check_core('02. Свободно мест',get_available_seats(5)=0);
SELECT pg_temp.check_core('03. Заполненность',get_tour_occupancy(5)=100);
SELECT pg_temp.check_core('04. Историческая стоимость',get_booking_total(10)=170000);
SELECT pg_temp.check_core('05. Поступления',get_paid_amount(10)=85000);
SELECT pg_temp.check_core('06. Остаток',get_remaining_amount(10)=85000);
SELECT pg_temp.check_core('07. Несуществующая бронь',get_booking_total(-999) IS NULL AND get_paid_amount(-999) IS NULL);
SELECT pg_temp.check_core('08. Граница 14 суток',mode='FULL' AND first_deadline=TIMESTAMPTZ '2026-12-01 12:00+03' AND first_deadline=final_deadline) FROM calculate_payment_deadlines('2026-11-30 12:00+03','2026-12-14 12:00+03');
SELECT pg_temp.check_core('09. До выезда менее суток',mode='FULL' AND final_deadline=TIMESTAMPTZ '2026-11-30 18:00+03') FROM calculate_payment_deadlines('2026-11-30 12:00+03','2026-11-30 18:00+03');
SELECT pg_temp.check_core('10. Сроки совпадают',mode='STANDARD' AND first_deadline=final_deadline) FROM calculate_payment_deadlines('2026-11-30 12:00+03','2026-12-15 12:00+03');
SELECT pg_temp.reject_core('11. Тур начался',$q$SELECT * FROM calculate_payment_deadlines('2026-11-30 12:00+03','2026-11-30 12:00+03')$q$,'Тур уже начался');
DO $$ DECLARE bid integer; pid integer; n bigint; BEGIN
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
END $$;
SELECT * FROM core_results ORDER BY test;
SELECT count(*) AS total,count(*) FILTER(WHERE result='PASS') AS passed,count(*) FILTER(WHERE result='FAIL') AS failed FROM core_results;
ROLLBACK;
