-- ConTour | ПР 9. Компактные примеры для отчёта, только contour_pr9_check, postgres.
-- Все действия и изменение ACL откатываются. Хэши и токены не выводятся.
BEGIN;
SET LOCAL search_path=pg_catalog,public,pg_temp;
DO $$ BEGIN IF current_database()<>'contour_pr9_check' THEN RAISE EXCEPTION 'Демонстрация только на contour_pr9_check'; END IF; PERFORM contour_write_lock(); END $$;
DROP TABLE IF EXISTS pg_temp.ct9_results;
CREATE TEMP TABLE ct9_results (test_no integer PRIMARY KEY, category text, scenario text, expected text, actual text, result text, detail text) ON COMMIT DROP;
CREATE OR REPLACE FUNCTION pg_temp.ct9_case(p_no int,p_category text,p_title text,p_actor int,p_token text,p_sql text,p_expected text,p_post text DEFAULT NULL,p_message text DEFAULT NULL,p_clock text DEFAULT NULL) RETURNS void
LANGUAGE plpgsql SECURITY INVOKER AS $$
DECLARE v_login text:='contour_login_'||p_category; v_state text; v_msg text; v_ok boolean:=false; v_bool boolean; v_switched boolean:=false;
BEGIN
 BEGIN
  PERFORM set_config('contour.actor_id',coalesce(p_actor::text,''),true);
  PERFORM set_config('contour.session_token',coalesce(p_token,''),true);
  PERFORM set_config('contour.test_now',coalesce(p_clock,''),true);
  EXECUTE format('SET LOCAL SESSION AUTHORIZATION %I',v_login);
  IF session_user::text<>v_login OR current_user::text<>v_login THEN RAISE EXCEPTION 'CT9: не удалось переключить SESSION USER'; END IF;
  v_switched:=true;
  IF p_expected='OK' AND p_post IS NULL THEN EXECUTE p_sql INTO v_bool;
  ELSE EXECUTE p_sql; END IF;
  -- Возвращаемся к postgres только для фиксации результата и проверки состояния.
  EXECUTE 'SET LOCAL SESSION AUTHORIZATION DEFAULT';
  IF p_expected<>'OK' THEN RAISE EXCEPTION 'CT9_UNEXPECTED_SUCCESS' USING ERRCODE='P0001'; END IF;
  IF p_post IS NOT NULL THEN EXECUTE p_post INTO v_bool; END IF;
  IF v_bool IS DISTINCT FROM true THEN RAISE EXCEPTION 'CT9_FALSE_POSTCONDITION' USING ERRCODE='P0001'; END IF;
  v_ok:=true; v_state:='OK'; v_msg:='Разрешённое действие и проверка результата выполнены';
 EXCEPTION WHEN OTHERS THEN
  GET STACKED DIAGNOSTICS v_state=RETURNED_SQLSTATE,v_msg=MESSAGE_TEXT;
  -- Подтранзакция откатила ошибочную либо неожиданно разрешённую операцию.
  EXECUTE 'SET LOCAL SESSION AUTHORIZATION DEFAULT';
  v_ok:=v_switched AND p_expected<>'OK' AND v_state=p_expected AND v_msg NOT IN ('CT9_UNEXPECTED_SUCCESS','CT9_FALSE_POSTCONDITION') AND (p_message IS NULL OR position(p_message in v_msg)>0);
 END;
 EXECUTE 'SET LOCAL SESSION AUTHORIZATION DEFAULT';
 PERFORM set_config('contour.actor_id','',true);
 PERFORM set_config('contour.session_token','',true);
 PERFORM set_config('contour.test_now','',true);
 INSERT INTO pg_temp.ct9_results VALUES(p_no,p_category,p_title,p_expected,v_state,CASE WHEN v_ok THEN 'PASS' ELSE 'FAIL' END,v_msg);
END $$;
CREATE OR REPLACE FUNCTION pg_temp.ct9_issue(p_id integer) RETURNS text LANGUAGE sql SECURITY INVOKER AS $$
 SELECT public.issue_session(a.account_id,a.password_hash) FROM public.accounts a WHERE a.account_id=p_id
$$;
DO $demo$ DECLARE m text; a text; g6 text; g7 text; adm text; BEGIN
 m:=pg_temp.ct9_issue(1); a:=pg_temp.ct9_issue(4); g6:=pg_temp.ct9_issue(6); g7:=pg_temp.ct9_issue(7); adm:=pg_temp.ct9_issue(10);
 PERFORM pg_temp.ct9_case(1,'manager','Просмотр клиентов',1,m,'SELECT count(*)=25 FROM clients','OK');
 PERFORM pg_temp.ct9_case(2,'accountant','Расчёт финансового остатка',4,a,'SELECT total=170000 AND remaining=85000 FROM get_booking_finance(10)','OK');
 PERFORM pg_temp.ct9_case(3,'guide','Просмотр назначенной группы',7,g7,'SELECT count(*)=2 FROM get_guide_tourists(6)','OK');
 PERFORM pg_temp.ct9_case(4,'admin','Просмотр общего журнала',10,adm,$q$SELECT count(*)>0 FROM get_audit_log('2026-01-01 00:00+03','2027-01-01 00:00+03')$q$,'OK');
 PERFORM pg_temp.ct9_case(5,'manager','Регистрация платежа чужой роли',1,m,'CALL register_payment(10,85000,NULL)','42501');
 PERFORM pg_temp.ct9_case(6,'accountant','Прямое изменение суммы платежа',4,a,'UPDATE payments SET amount=1 WHERE booking_id=10','42501');
 PERFORM pg_temp.ct9_case(7,'guide','Просмотр чужой группы',6,g6,'SELECT * FROM get_guide_tourists(6)','42501',NULL,'Тур не назначен');
 PERFORM pg_temp.ct9_case(8,'guide','Подмена сотрудника той же роли',7,g6,'SELECT * FROM get_guide_tourists(6)','42501',NULL,'действительная сессия');
 PERFORM pg_temp.ct9_case(9,'admin','Удаление записи журнала',10,adm,'DELETE FROM audit_logs WHERE audit_id=1','42501');
 -- Доказательство GRANT/REVOKE на реальном прикладном объекте; изменение прав временное.
 PERFORM pg_temp.ct9_case(10,'manager','До REVOKE: функция разрешена',1,m,'SELECT total=170000 FROM get_booking_finance(10)','OK');
 EXECUTE 'REVOKE EXECUTE ON FUNCTION public.get_booking_finance(integer) FROM contour_manager';
 PERFORM pg_temp.ct9_case(11,'manager','После REVOKE: функция запрещена',1,m,'SELECT * FROM get_booking_finance(10)','42501');
 EXECUTE 'GRANT EXECUTE ON FUNCTION public.get_booking_finance(integer) TO contour_manager';
 PERFORM pg_temp.ct9_case(12,'manager','После GRANT: доступ восстановлен',1,m,'SELECT total=170000 FROM get_booking_finance(10)','OK');
END $demo$;
SELECT test_no,category,scenario,expected,actual,result,detail FROM ct9_results WHERE test_no<=9 ORDER BY test_no;
SELECT test_no,category,scenario,expected,actual,result,detail FROM ct9_results WHERE test_no>=10 ORDER BY test_no;
ROLLBACK;
