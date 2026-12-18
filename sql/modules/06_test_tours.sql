-- ConTour | ПР 8, этап 3. Туры, маршруты, гиды и жизненный цикл.
BEGIN;
SET LOCAL search_path=public;
SET LOCAL TIME ZONE 'Europe/Moscow';
SELECT set_config('contour.test_now','2026-11-30 12:00:00+03',true);
SELECT set_config('contour.actor_id','10',true);
DROP TABLE IF EXISTS pg_temp.tour_results;
DROP TABLE IF EXISTS pg_temp.tour_diagnostics;
CREATE TEMP TABLE tour_results(test text,result text,detail text) ON COMMIT DROP;
CREATE TEMP TABLE tour_diagnostics(step text, sqlstate_code text, message text, context text) ON COMMIT DROP;
CREATE OR REPLACE FUNCTION pg_temp.check_tour(p_test text,p_ok boolean,p_detail text DEFAULT '') RETURNS void LANGUAGE plpgsql AS $$ BEGIN INSERT INTO tour_results VALUES(p_test,CASE WHEN p_ok IS TRUE THEN 'PASS' ELSE 'FAIL' END,p_detail); END $$;
CREATE OR REPLACE FUNCTION pg_temp.reject_tour(p_test text,p_sql text,p_message text) RETURNS void LANGUAGE plpgsql AS $$
DECLARE msg text;
BEGIN
 BEGIN EXECUTE p_sql; RAISE EXCEPTION 'TEST_UNEXPECTED_SUCCESS';
 EXCEPTION WHEN OTHERS THEN GET STACKED DIAGNOSTICS msg=MESSAGE_TEXT; END;
 PERFORM pg_temp.check_tour(p_test,msg<>'TEST_UNEXPECTED_SUCCESS' AND position(p_message in msg)>0,msg);
END $$;

-- Выполнение сценариев без промежуточных пустых SELECT.
DO $runner$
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
END $runner$;

SELECT * FROM tour_results ORDER BY test;
SELECT * FROM tour_diagnostics;
SELECT 30 AS planned, count(*) AS total, count(*) FILTER (WHERE result='PASS') AS passed, count(*) FILTER (WHERE result='FAIL') AS failed, 30-count(*) AS not_completed, (SELECT count(*) FROM tour_diagnostics) AS execution_errors, CASE WHEN count(*)=30 AND count(*) FILTER (WHERE result='PASS')=30 AND NOT EXISTS (SELECT 1 FROM tour_diagnostics) THEN 'PASS' ELSE 'FAIL' END AS result FROM tour_results;
ROLLBACK;
