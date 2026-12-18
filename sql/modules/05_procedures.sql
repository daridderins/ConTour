-- ConTour | ПР 8, этап 1. FR-04, FR-06: явные операции. COMMIT выполняет клиент.
BEGIN;
SET LOCAL search_path=public;
CREATE OR REPLACE PROCEDURE create_booking(IN p_application_id integer, IN p_tour_id integer, IN p_count integer, INOUT p_booking_id integer DEFAULT NULL)
LANGUAGE plpgsql SET search_path=pg_catalog,public AS $$
BEGIN
 PERFORM contour_write_lock();
 PERFORM contour_require_actor('MANAGER');
 -- Значения цены, сроков и статуса устанавливает BEFORE INSERT.
 INSERT INTO bookings(application_id,tour_id,tourists_count) VALUES(p_application_id,p_tour_id,p_count) RETURNING booking_id INTO p_booking_id;
END $$;
CREATE OR REPLACE PROCEDURE register_payment(IN p_booking_id integer, IN p_amount numeric, INOUT p_payment_id integer DEFAULT NULL)
LANGUAGE plpgsql SET search_path=pg_catalog,public AS $$
BEGIN
 PERFORM contour_write_lock();
 PERFORM contour_require_actor('ACCOUNTANT');
 IF p_amount IS NULL OR p_amount<>round(p_amount,2) THEN RAISE EXCEPTION 'Укажите сумму с точностью до копеек'; END IF;
 -- Тип и даты определяет BEFORE INSERT, статус брони — AFTER INSERT.
 INSERT INTO payments(booking_id,amount) VALUES(p_booking_id,p_amount) RETURNING payment_id INTO p_payment_id;
END $$;
-- FR-09: отмена клиентом; возврат создаётся автоматически триггером.
CREATE OR REPLACE PROCEDURE cancel_booking(IN p_booking_id integer)
LANGUAGE plpgsql SET search_path=pg_catalog,public AS $$
BEGIN
 PERFORM contour_write_lock(); PERFORM contour_require_actor('MANAGER');
 UPDATE bookings SET status='CANCELLED_CLIENT' WHERE booking_id=p_booking_id AND status IN ('WAITING_PREPAYMENT','WAITING_FULL_PAYMENT','WAITING_BALANCE','PAID');
 IF NOT FOUND THEN RAISE EXCEPTION 'Бронь недоступна для отмены'; END IF;
END $$;
-- FR-18: подтверждение фактической выплаты, сумма неизменна.
CREATE OR REPLACE PROCEDURE confirm_refund(IN p_payment_id integer)
LANGUAGE plpgsql SET search_path=pg_catalog,public AS $$
BEGIN
 PERFORM contour_write_lock(); PERFORM contour_require_actor('ACCOUNTANT');
 UPDATE payments SET confirmed_at=contour_now() WHERE payment_id=p_payment_id AND operation_type='REFUND' AND confirmed_at IS NULL;
 IF NOT FOUND THEN RAISE EXCEPTION 'Возврат недоступен для подтверждения'; END IF;
END $$;
-- FR-08: повторный запуск безопасен, обработка только активных просрочек.
CREATE OR REPLACE PROCEDURE process_expired_bookings()
LANGUAGE plpgsql SET search_path=pg_catalog,public AS $$
DECLARE r record;
BEGIN
 PERFORM contour_write_lock(); PERFORM contour_require_system();
 FOR r IN SELECT * FROM get_overdue_bookings(contour_now()) LOOP
  UPDATE bookings SET status='CANCELLED_NONPAYMENT' WHERE booking_id=r.booking_id;
 END LOOP;
END $$;
-- FR-12: массовая отмена через триггер тура.
CREATE OR REPLACE PROCEDURE cancel_tour(IN p_tour_id integer)
LANGUAGE plpgsql SET search_path=pg_catalog,public AS $$
BEGIN
 PERFORM contour_write_lock(); PERFORM contour_require_actor('ADMIN');
 UPDATE tours SET status='CANCELLED' WHERE tour_id=p_tour_id AND status IN ('DRAFT','OPEN') AND start_at>contour_now();
 IF NOT FOUND THEN RAISE EXCEPTION 'Тур недоступен для отмены'; END IF;
END $$;

-- FR-11: открытие продаж; готовность контролирует триггер.
CREATE OR REPLACE PROCEDURE open_tour(p_tour_id integer) LANGUAGE plpgsql SET search_path=pg_catalog,public AS $$
BEGIN
 PERFORM contour_write_lock(); PERFORM contour_require_actor('ADMIN');
 UPDATE tours SET status='OPEN' WHERE tour_id=p_tour_id AND status='DRAFT';
 IF NOT FOUND THEN RAISE EXCEPTION 'Тур недоступен для открытия'; END IF;
END $$;
CREATE OR REPLACE PROCEDURE assign_guide(p_tour_id integer,p_employee_id integer) LANGUAGE plpgsql SET search_path=pg_catalog,public AS $$
BEGIN
 PERFORM contour_write_lock(); PERFORM contour_require_actor('ADMIN');
 INSERT INTO tour_guides(tour_id,employee_id) VALUES(p_tour_id,p_employee_id);
END $$;
CREATE OR REPLACE PROCEDURE unassign_guide(p_tour_id integer,p_employee_id integer) LANGUAGE plpgsql SET search_path=pg_catalog,public AS $$
BEGIN
 PERFORM contour_write_lock(); PERFORM contour_require_actor('ADMIN');
 DELETE FROM tour_guides WHERE tour_id=p_tour_id AND employee_id=p_employee_id;
 IF NOT FOUND THEN RAISE EXCEPTION 'Назначение не найдено'; END IF;
END $$;
-- FR-08/11: перед началом сначала обработать просрочки; при неготовности всё откатывается.
CREATE OR REPLACE PROCEDURE start_tour(p_tour_id integer) LANGUAGE plpgsql SET search_path=pg_catalog,public AS $$
BEGIN
 PERFORM contour_write_lock(); PERFORM contour_require_system();
 UPDATE bookings SET status='CANCELLED_NONPAYMENT' WHERE tour_id=p_tour_id AND booking_id IN (SELECT booking_id FROM get_overdue_bookings(contour_now()));
 UPDATE tours SET status='IN_PROGRESS' WHERE tour_id=p_tour_id AND status='OPEN';
 IF NOT FOUND THEN RAISE EXCEPTION 'Тур недоступен для начала'; END IF;
END $$;
CREATE OR REPLACE PROCEDURE complete_tour(p_tour_id integer) LANGUAGE plpgsql SET search_path=pg_catalog,public AS $$
BEGIN
 PERFORM contour_write_lock(); PERFORM contour_require_system();
 UPDATE tours SET status='COMPLETED' WHERE tour_id=p_tour_id AND status='IN_PROGRESS';
 IF NOT FOUND THEN RAISE EXCEPTION 'Тур недоступен для завершения'; END IF;
END $$;
-- Планировщик вызывает эту процедуру; неготовые туры остаются OPEN для диагностики.
CREATE OR REPLACE PROCEDURE process_tour_lifecycle() LANGUAGE plpgsql SET search_path=pg_catalog,public AS $$
DECLARE r record; ts timestamptz;
BEGIN
 PERFORM contour_write_lock(); PERFORM contour_require_system(); ts:=contour_now();
 CALL process_expired_bookings();
 FOR r IN SELECT t.tour_id FROM tours t CROSS JOIN LATERAL get_tour_readiness(t.tour_id) x WHERE t.status='OPEN' AND t.start_at<=ts AND t.end_at>ts AND x.has_route AND x.has_guide AND x.unpaid_bookings=0 AND x.incomplete_bookings=0 ORDER BY t.tour_id LOOP
 CALL start_tour(r.tour_id); END LOOP;
 FOR r IN SELECT tour_id FROM tours WHERE status='IN_PROGRESS' AND end_at<=ts ORDER BY tour_id LOOP CALL complete_tour(r.tour_id); END LOOP;
END $$;

-- FR-02: закрытие без брони; статус вычисляется.
CREATE OR REPLACE PROCEDURE close_application(p_application_id integer) LANGUAGE plpgsql SET search_path=pg_catalog,public AS $$
BEGIN
 PERFORM contour_write_lock(); PERFORM contour_require_actor('MANAGER');
 UPDATE applications SET closed_at=contour_now() WHERE application_id=p_application_id AND closed_at IS NULL AND NOT EXISTS(SELECT 1 FROM bookings b WHERE b.application_id=p_application_id);
 IF NOT FOUND THEN RAISE EXCEPTION 'Заявка недоступна для закрытия'; END IF;
END $$;
CREATE OR REPLACE PROCEDURE block_account(p_account_id integer) LANGUAGE plpgsql SET search_path=pg_catalog,public AS $$
BEGIN
 PERFORM contour_write_lock(); PERFORM contour_require_actor('ADMIN');
 UPDATE accounts SET is_active=false WHERE account_id=p_account_id AND is_active;
 IF NOT FOUND THEN RAISE EXCEPTION 'Аккаунт недоступен для блокировки'; END IF;
END $$;
CREATE OR REPLACE PROCEDURE change_account_role(p_account_id integer,p_role_code text) LANGUAGE plpgsql SET search_path=pg_catalog,public AS $$
DECLARE rid integer;
BEGIN
 PERFORM contour_write_lock(); PERFORM contour_require_actor('ADMIN');
 SELECT role_id INTO rid FROM roles WHERE code=p_role_code;
 IF NOT FOUND THEN RAISE EXCEPTION 'Роль не найдена'; END IF;
 UPDATE accounts SET role_id=rid WHERE account_id=p_account_id AND role_id<>rid;
 IF NOT FOUND THEN RAISE EXCEPTION 'Аккаунт не найден или роль не изменена'; END IF;
END $$;
-- Вызов только после успешной проверки пароля / при выходе доверенным backend.
CREATE OR REPLACE PROCEDURE log_auth_event(p_action text) LANGUAGE plpgsql SET search_path=pg_catalog,public AS $$
DECLARE id integer; code_value text;
BEGIN
 PERFORM contour_write_lock(); id:=contour_require_actor();
 IF p_action IS NULL OR p_action NOT IN ('LOGIN','LOGOUT') THEN RAISE EXCEPTION 'Недопустимое событие авторизации'; END IF;
 SELECT r.code INTO code_value FROM accounts a JOIN roles r USING(role_id) WHERE a.account_id=id;
 INSERT INTO audit_logs(actor_account_id,actor_role,action_type,entity_type,entity_id,created_at) VALUES(id,code_value,p_action,'Account',id,contour_now());
END $$;
-- Отдельное решение администратора: плановая дата прошла, фактический старт не зарегистрирован.
-- p_confirm_not_started передаётся только после явного подтверждения в интерфейсе.
CREATE OR REPLACE PROCEDURE cancel_unstarted_tour(p_tour_id integer,p_confirm_not_started boolean) LANGUAGE plpgsql SET search_path=pg_catalog,public AS $$
BEGIN
 PERFORM contour_write_lock(); PERFORM contour_require_actor('ADMIN');
 IF p_confirm_not_started IS NOT TRUE THEN RAISE EXCEPTION 'Подтвердите, что поездка не состоялась'; END IF;
 UPDATE tours SET status='CANCELLED' WHERE tour_id=p_tour_id AND status='OPEN' AND start_at<=contour_now();
 IF NOT FOUND THEN RAISE EXCEPTION 'Тур недоступен для отмены как несостоявшийся'; END IF;
END $$;
COMMIT;
