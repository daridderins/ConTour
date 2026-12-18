-- ConTour | ПР 8: заявки, туристы, аккаунты, интерфейс, аудит.
-- Каждый сценарий изолирован под-транзакцией; даже успешные изменения откатываются.
BEGIN;
SET LOCAL search_path=public;
SET LOCAL TIME ZONE 'Europe/Moscow';
SELECT set_config('contour.test_now','2026-11-30 12:00:00+03',true);
DROP TABLE IF EXISTS pg_temp.final_results;
CREATE TEMP TABLE final_results(test text,result text,detail text) ON COMMIT DROP;
CREATE OR REPLACE FUNCTION pg_temp.run_final(p_test text,p_actor text,p_sql text,p_error text DEFAULT NULL) RETURNS void LANGUAGE plpgsql AS $runner$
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
END $runner$;
-- Проверка многошаговых операций: возвращает boolean, откат обеспечивается run_final.
CREATE OR REPLACE FUNCTION pg_temp.case_client() RETURNS boolean LANGUAGE plpgsql AS $$
DECLARE id integer; n bigint;
BEGIN
 SELECT count(*) INTO n FROM audit_logs;
 INSERT INTO clients(last_name,first_name,phone) VALUES('Тест','Клиент','000') RETURNING client_id INTO id;
 UPDATE clients SET phone='111' WHERE client_id=id;
 RETURN (SELECT phone FROM clients WHERE client_id=id)='111' AND (SELECT count(*) FROM audit_logs WHERE entity_type='Client' AND entity_id=id AND actor_account_id=1)=2 AND (SELECT count(*) FROM audit_logs)=n+2;
END $$;
CREATE OR REPLACE FUNCTION pg_temp.case_application() RETURNS boolean LANGUAGE plpgsql AS $$
DECLARE id integer; n bigint;
BEGIN
 SELECT count(*) INTO n FROM audit_logs;
 INSERT INTO applications(client_id,manager_id,preferred_country,desired_start_date,desired_end_date,tourists_count,max_budget) VALUES(1,1,'Италия','2026-12-20','2027-01-05',2,210000) RETURNING application_id INTO id;
 IF get_application_status(id)<>'NEW' THEN RETURN false; END IF;
 CALL close_application(id);
 RETURN get_application_status(id)='CLOSED' AND (SELECT count(*) FROM audit_logs)=n+2;
END $$;
CREATE OR REPLACE FUNCTION pg_temp.case_tourist() RETURNS boolean LANGUAGE plpgsql AS $$
DECLARE id integer; bid integer; n bigint;
BEGIN
 CALL create_booking(31,8,2,bid);
 SELECT count(*) INTO n FROM audit_logs;
 INSERT INTO tourists(booking_id,last_name,first_name,birth_date,passport_country,passport_number,passport_issue_date) VALUES(bid,'Тест','Турист','1990-01-01','Россия','DEMO-NEW','2020-01-01') RETURNING tourist_id INTO id;
 UPDATE tourists SET passport_number='DEMO-CHANGED' WHERE tourist_id=id;
 RETURN (SELECT passport_number FROM tourists WHERE tourist_id=id)='DEMO-CHANGED' AND (SELECT count(*) FROM audit_logs WHERE entity_type='Tourist' AND entity_id=id AND actor_account_id=1)=2 AND (SELECT count(*) FROM audit_logs)=n+2
 AND NOT EXISTS(SELECT 1 FROM audit_logs WHERE entity_type='Tourist' AND entity_id=id AND (coalesce(old_data,'{}') ?| ARRAY['passport_number','passport_country','passport_series','passport_issue_date','passport_expiry_date','birth_date'] OR coalesce(new_data,'{}') ?| ARRAY['passport_number','passport_country','passport_series','passport_issue_date','passport_expiry_date','birth_date']));
END $$;
CREATE OR REPLACE FUNCTION pg_temp.case_account() RETURNS boolean LANGUAGE plpgsql AS $$
DECLARE eid integer; aid integer; ph varchar; n bigint;
BEGIN
 SELECT password_hash INTO ph FROM accounts WHERE account_id=4;
 SELECT count(*) INTO n FROM audit_logs;
 INSERT INTO employees(last_name,first_name) VALUES('Тест','Сотрудник') RETURNING employee_id INTO eid;
 INSERT INTO accounts(employee_id,role_id,username,password_hash) VALUES(eid,2,'test_final_account',ph) RETURNING account_id INTO aid;
 CALL change_account_role(aid,'GUIDE'); CALL block_account(aid);
 RETURN EXISTS(SELECT 1 FROM accounts WHERE account_id=aid AND role_id=3 AND NOT is_active) AND (SELECT count(*) FROM audit_logs)=n+4 AND NOT EXISTS(SELECT 1 FROM audit_logs WHERE entity_type='Account' AND entity_id=aid AND (coalesce(old_data,'{}') ? 'password_hash' OR coalesce(new_data,'{}') ? 'password_hash'));
END $$;
CREATE OR REPLACE FUNCTION pg_temp.case_auth() RETURNS boolean LANGUAGE plpgsql AS $$
DECLARE n bigint;
BEGIN
 SELECT count(*) INTO n FROM audit_logs; CALL log_auth_event('LOGIN'); CALL log_auth_event('LOGOUT');
 RETURN (SELECT count(*) FROM audit_logs)=n+2 AND (SELECT count(*) FROM audit_logs WHERE actor_account_id=1 AND entity_type='Account' AND action_type IN ('LOGIN','LOGOUT') AND created_at=contour_now())>=2;
END $$;
CREATE OR REPLACE FUNCTION pg_temp.case_integration() RETURNS boolean LANGUAGE plpgsql AS $$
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
END $$;
CREATE OR REPLACE FUNCTION pg_temp.case_missed_tour() RETURNS boolean LANGUAGE plpgsql AS $$
DECLARE n bigint;
BEGIN
 -- Tour 6 has not actually started; demonstrate administrator confirmation after the scheduled start.
 PERFORM set_config('contour.test_now','2026-12-10 10:00+03',true);
 SELECT count(*) INTO n FROM audit_logs;
 CALL cancel_unstarted_tour(6,true);
 RETURN (SELECT status FROM tours WHERE tour_id=6)='CANCELLED' AND (SELECT status FROM bookings WHERE booking_id=16)='CANCELLED_AGENCY'
 AND EXISTS(SELECT 1 FROM payments WHERE booking_id=16 AND operation_type='REFUND' AND amount=60000 AND confirmed_at IS NULL)
 AND (SELECT count(*) FROM audit_logs)>n;
END $$;
DO $tests$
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
END $tests$;
SELECT * FROM final_results ORDER BY test;
SELECT 67 AS planned,count(*) AS total,count(*) FILTER(WHERE result='PASS') AS passed,count(*) FILTER(WHERE result='FAIL') AS failed,67-count(*) AS not_completed,CASE WHEN count(*)=67 AND count(*) FILTER(WHERE result='PASS')=67 THEN 'PASS' ELSE 'FAIL' END AS result FROM final_results;
ROLLBACK;
