-- ConTour | ПР 8: финальная редакция. Альтернатива запуску трёх файлов 04–06.
BEGIN;
SET LOCAL search_path=public;
-- 04_functions.sql
-- ConTour | ПР 8, этап 1. Вычисления и контекст операции.
SET LOCAL search_path=public;
-- BR-01: неотменённые брони занимают места, включая исторические завершённые.
CREATE OR REPLACE FUNCTION get_occupied_seats(p_tour_id integer) RETURNS bigint
LANGUAGE plpgsql STABLE SET search_path=pg_catalog,public AS $$
BEGIN
 IF NOT EXISTS(SELECT 1 FROM tours WHERE tour_id=p_tour_id) THEN RAISE EXCEPTION 'Тур не найден'; END IF;
 RETURN (SELECT coalesce(sum(tourists_count),0) FROM bookings WHERE tour_id=p_tour_id AND status NOT IN ('CANCELLED_CLIENT','CANCELLED_NONPAYMENT','CANCELLED_AGENCY'));
END $$;
CREATE OR REPLACE FUNCTION get_available_seats(p_tour_id integer) RETURNS bigint
LANGUAGE sql STABLE SET search_path=pg_catalog,public AS $$ SELECT capacity-get_occupied_seats(p_tour_id) FROM tours WHERE tour_id=p_tour_id $$;
CREATE OR REPLACE FUNCTION get_tour_occupancy(p_tour_id integer) RETURNS numeric
LANGUAGE sql STABLE SET search_path=pg_catalog,public AS $$ SELECT round(100.0*get_occupied_seats(p_tour_id)/capacity,2) FROM tours WHERE tour_id=p_tour_id $$;
-- FR-06: цена брони историческая, возвраты не являются поступлениями.
CREATE OR REPLACE FUNCTION get_booking_total(p_booking_id integer) RETURNS numeric
LANGUAGE sql STABLE SET search_path=pg_catalog,public AS $$ SELECT tourists_count*agreed_unit_price FROM bookings WHERE booking_id=p_booking_id $$;
CREATE OR REPLACE FUNCTION get_paid_amount(p_booking_id integer) RETURNS numeric
LANGUAGE sql STABLE SET search_path=pg_catalog,public AS $$ SELECT CASE WHEN EXISTS(SELECT 1 FROM bookings WHERE booking_id=p_booking_id) THEN coalesce((SELECT sum(amount) FROM payments WHERE booking_id=p_booking_id AND operation_type<>'REFUND' AND confirmed_at IS NOT NULL),0) END $$;
CREATE OR REPLACE FUNCTION get_remaining_amount(p_booking_id integer) RETURNS numeric
LANGUAGE sql STABLE SET search_path=pg_catalog,public AS $$ SELECT get_booking_total(p_booking_id)-get_paid_amount(p_booking_id) $$;
-- BR-02/03: 48, 336 и 24 часа; точная граница не зависит от перехода на летнее время.
CREATE OR REPLACE FUNCTION calculate_payment_deadlines(p_created timestamptz,p_start timestamptz)
RETURNS TABLE(mode payment_mode,first_deadline timestamptz,final_deadline timestamptz)
LANGUAGE plpgsql IMMUTABLE SET search_path=pg_catalog,public AS $$
BEGIN
 IF p_created IS NULL OR p_start IS NULL OR NOT isfinite(p_created) OR NOT isfinite(p_start) OR p_start<=p_created THEN RAISE EXCEPTION 'Тур уже начался или дата недопустима'; END IF;
 IF p_start-p_created<=interval '336 hours' THEN
  mode:='FULL'; first_deadline:=least(p_created+interval '24 hours',p_start); final_deadline:=first_deadline;
 ELSE
  mode:='STANDARD'; final_deadline:=p_start-interval '336 hours'; first_deadline:=least(p_created+interval '48 hours',final_deadline);
 END IF;
 RETURN NEXT;
END $$;
-- Только владелец БД/его роль может установить контрольные часы. Для сайта часы серверные.
CREATE OR REPLACE FUNCTION contour_now() RETURNS timestamptz
LANGUAGE plpgsql VOLATILE SET search_path=pg_catalog,public AS $$
DECLARE v text:=nullif(current_setting('contour.test_now',true),'');
BEGIN
 IF v IS NOT NULL THEN
  IF NOT pg_has_role(session_user,(SELECT relowner FROM pg_class WHERE oid='public.bookings'::regclass),'MEMBER') THEN RAISE EXCEPTION 'Контрольное время запрещено' USING ERRCODE='42501'; END IF;
  RETURN v::timestamptz;
 END IF;
 RETURN clock_timestamp();
END $$;
-- Контекст не является аутентификацией: его устанавливает доверенный backend.
CREATE OR REPLACE FUNCTION contour_require_actor(p_role text DEFAULT NULL) RETURNS integer
LANGUAGE plpgsql VOLATILE SET search_path=pg_catalog,public AS $$
DECLARE v_id integer:=nullif(current_setting('contour.actor_id',true),'')::integer; v_role text;
BEGIN
 SELECT r.code INTO v_role FROM accounts a JOIN roles r USING(role_id) WHERE a.account_id=v_id AND a.is_active;
 IF v_role IS NULL OR (p_role IS NOT NULL AND v_role<>p_role) THEN RAISE EXCEPTION 'Нет полномочий для операции' USING ERRCODE='42501'; END IF;
 RETURN v_id;
END $$;
-- Учебная локальная система: сериализация записей, без глобального счётчика мест.
-- Все операции изменения используют одинаковую транзакционную блокировку.
CREATE OR REPLACE FUNCTION contour_write_lock() RETURNS void
LANGUAGE plpgsql VOLATILE SET search_path=pg_catalog,public AS $$
BEGIN
 IF current_setting('transaction_isolation')<>'read committed' THEN RAISE EXCEPTION 'Для операций ConTour требуется READ COMMITTED'; END IF;
 PERFORM pg_advisory_xact_lock(812076,1);
END $$;
-- BR-04: расчёт обязательства на момент отмены (не факт выплаты).
CREATE OR REPLACE FUNCTION calculate_refund(p_booking_id integer,p_cause booking_status,p_at timestamptz)
RETURNS numeric LANGUAGE plpgsql STABLE SET search_path=pg_catalog,public AS $$
DECLARE b bookings%ROWTYPE; s timestamptz; rate numeric;
BEGIN
 SELECT * INTO b FROM bookings WHERE booking_id=p_booking_id;
 IF NOT FOUND THEN RAISE EXCEPTION 'Бронь не найдена'; END IF;
 SELECT start_at INTO s FROM tours WHERE tour_id=b.tour_id;
 IF p_at IS NULL OR NOT isfinite(p_at) OR p_at<b.created_at THEN RAISE EXCEPTION 'Недопустимое время отмены'; END IF;
 CASE p_cause
 WHEN 'CANCELLED_CLIENT' THEN
  IF p_at>=s THEN RAISE EXCEPTION 'Тур уже начался'; END IF;
  rate:=CASE WHEN s-p_at>interval '24 hours' THEN 0.5 ELSE 0.25 END;
 WHEN 'CANCELLED_AGENCY' THEN rate:=1;
 WHEN 'CANCELLED_NONPAYMENT' THEN rate:=0;
 ELSE RAISE EXCEPTION 'Недопустимая причина отмены'; END CASE;
 RETURN round(get_paid_amount(p_booking_id)*rate,2);
END $$;
-- BR-02/03: единый предикат просрочки, с учётом запрета оплаты после выезда.
CREATE OR REPLACE FUNCTION get_overdue_bookings(p_at timestamptz)
RETURNS TABLE(booking_id integer) LANGUAGE sql STABLE SET search_path=pg_catalog,public AS $$
 SELECT b.booking_id FROM bookings b JOIN tours t USING(tour_id)
 WHERE b.status IN ('WAITING_PREPAYMENT','WAITING_FULL_PAYMENT','WAITING_BALANCE')
 AND (p_at>=t.start_at OR p_at>CASE WHEN b.status='WAITING_BALANCE' THEN b.final_payment_deadline ELSE b.first_payment_deadline END)
 ORDER BY b.booking_id
$$;
-- Автономный исполнитель: пока только владелец БД, отдельная роль появится в ПР 9.
CREATE OR REPLACE FUNCTION contour_require_system() RETURNS void
LANGUAGE plpgsql VOLATILE SET search_path=pg_catalog,public AS $$
BEGIN
 IF nullif(current_setting('contour.actor_id',true),'') IS NOT NULL OR NOT pg_has_role(session_user,(SELECT relowner FROM pg_class WHERE oid='public.bookings'::regclass),'MEMBER') THEN
  RAISE EXCEPTION 'Нет полномочий системной операции' USING ERRCODE='42501';
 END IF;
END $$;

-- FR-11/14: готовность маршрута и назначений, готовность оплаченных участников.
CREATE OR REPLACE FUNCTION get_tour_readiness(p_tour_id integer)
RETURNS TABLE(has_route boolean,has_guide boolean,unpaid_bookings bigint,incomplete_bookings bigint)
LANGUAGE plpgsql STABLE SET search_path=pg_catalog,public AS $$
BEGIN
 IF NOT EXISTS(SELECT 1 FROM tours WHERE tour_id=p_tour_id) THEN RAISE EXCEPTION 'Тур не найден'; END IF;
 RETURN QUERY SELECT
 EXISTS(SELECT 1 FROM tour_cities WHERE tour_id=p_tour_id),
 EXISTS(SELECT 1 FROM tour_guides g JOIN accounts a USING(employee_id) JOIN roles r USING(role_id) WHERE g.tour_id=p_tour_id AND a.is_active AND r.code='GUIDE'),
 (SELECT count(*) FROM bookings b WHERE b.tour_id=p_tour_id AND b.status IN ('WAITING_PREPAYMENT','WAITING_FULL_PAYMENT','WAITING_BALANCE')),
 (SELECT count(*) FROM bookings b WHERE b.tour_id=p_tour_id AND b.status='PAID' AND (get_remaining_amount(b.booking_id)<>0 OR b.tourists_count<>(SELECT count(*) FROM tourists x WHERE x.booking_id=b.booking_id)));
END $$;
-- FR-11: интервалы [start,end), соседние поездки допустимы.
CREATE OR REPLACE FUNCTION guide_has_conflict(p_employee integer,p_tour integer,p_start timestamptz,p_end timestamptz)
RETURNS boolean LANGUAGE sql STABLE SET search_path=pg_catalog,public AS $$
 SELECT EXISTS(SELECT 1 FROM tour_guides g JOIN tours t USING(tour_id)
 WHERE g.employee_id=p_employee AND g.tour_id<>p_tour AND t.status<>'CANCELLED' AND t.start_at<p_end AND t.end_at>p_start)
$$;

-- Этап 4. Выборки для приложения. Контекст устанавливается доверенным backend.
CREATE OR REPLACE FUNCTION contour_require_staff() RETURNS integer LANGUAGE plpgsql VOLATILE SET search_path=pg_catalog,public AS $$
DECLARE id integer; code_value text;
BEGIN
 id:=contour_require_actor(); SELECT r.code INTO code_value FROM accounts a JOIN roles r USING(role_id) WHERE a.account_id=id;
 IF code_value NOT IN ('MANAGER','ACCOUNTANT') THEN RAISE EXCEPTION 'Нет полномочий для операции' USING ERRCODE='42501'; END IF;
 RETURN id;
END $$;
CREATE OR REPLACE FUNCTION get_application_status(p_application_id integer) RETURNS text LANGUAGE sql STABLE SET search_path=pg_catalog,public AS $$
 SELECT CASE WHEN EXISTS(SELECT 1 FROM bookings b WHERE b.application_id=a.application_id) THEN 'PROCESSED' WHEN a.closed_at IS NOT NULL THEN 'CLOSED' ELSE 'NEW' END FROM applications a WHERE a.application_id=p_application_id
$$;
CREATE OR REPLACE FUNCTION get_booking_finance(p_booking_id integer) RETURNS TABLE(total numeric,paid numeric,remaining numeric,refunded numeric,pending numeric) LANGUAGE plpgsql VOLATILE SET search_path=pg_catalog,public AS $$
BEGIN
 PERFORM contour_require_staff();
 RETURN QUERY SELECT get_booking_total(b.booking_id),get_paid_amount(b.booking_id),get_remaining_amount(b.booking_id),
 coalesce((SELECT sum(p.amount) FROM payments p WHERE p.booking_id=b.booking_id AND p.operation_type='REFUND' AND p.confirmed_at IS NOT NULL),0),
 coalesce((SELECT sum(p.amount) FROM payments p WHERE p.booking_id=b.booking_id AND p.operation_type='REFUND' AND p.confirmed_at IS NULL),0) FROM bookings b WHERE b.booking_id=p_booking_id;
END $$;
CREATE OR REPLACE FUNCTION find_matching_tours(p_application_id integer) RETURNS TABLE(tour_id integer,tour_name varchar,start_at timestamptz,end_at timestamptz,free_seats bigint,total_price numeric) LANGUAGE plpgsql VOLATILE SET search_path=pg_catalog,public AS $$
BEGIN
 PERFORM contour_require_actor('MANAGER');
 RETURN QUERY SELECT t.tour_id,t.name,t.start_at,t.end_at,get_available_seats(t.tour_id),t.price_per_person*a.tourists_count FROM applications a CROSS JOIN tours t
 WHERE a.application_id=p_application_id AND get_application_status(a.application_id)='NEW' AND t.status='OPEN' AND t.start_at>contour_now()
 AND (a.preferred_country IS NULL OR btrim(a.preferred_country)='' OR lower(t.country)=lower(btrim(a.preferred_country))) AND (a.preferred_category IS NULL OR t.category=a.preferred_category)
 AND (t.start_at AT TIME ZONE 'Europe/Moscow')::date>=a.desired_start_date AND (t.end_at AT TIME ZONE 'Europe/Moscow')::date<=a.desired_end_date
 AND get_available_seats(t.tour_id)>=a.tourists_count AND t.price_per_person*a.tourists_count<=a.max_budget ORDER BY 6,t.tour_id;
END $$;
CREATE OR REPLACE FUNCTION get_booking_history(p_booking_id integer) RETURNS TABLE(audit_id integer,created_at timestamptz,actor text,actor_role varchar,action_type varchar,entity_type varchar,entity_id integer,old_status text,new_status text,amount text,reason text) LANGUAGE plpgsql VOLATILE SET search_path=pg_catalog,public AS $$
BEGIN
 PERFORM contour_require_staff();
 RETURN QUERY SELECT l.audit_id,l.created_at,coalesce(nullif(concat_ws(' ',e.last_name,e.first_name,e.middle_name),''),'Система'),l.actor_role,l.action_type,l.entity_type,l.entity_id,l.old_data->>'status',l.new_data->>'status',coalesce(l.new_data->>'amount',l.old_data->>'amount'),l.reason
 FROM audit_logs l LEFT JOIN accounts a ON a.account_id=l.actor_account_id LEFT JOIN employees e ON e.employee_id=a.employee_id
 WHERE (l.entity_type='Booking' AND l.entity_id=p_booking_id) OR (l.entity_type IN ('Payment','Tourist') AND (l.old_data->>'booking_id'=p_booking_id::text OR l.new_data->>'booking_id'=p_booking_id::text)) ORDER BY l.created_at,l.audit_id;
END $$;
CREATE OR REPLACE FUNCTION contour_require_guide_tour(p_tour_id integer) RETURNS void LANGUAGE plpgsql VOLATILE SET search_path=pg_catalog,public AS $$
DECLARE id integer;
BEGIN
 id:=contour_require_actor('GUIDE');
 IF NOT EXISTS(SELECT 1 FROM accounts a JOIN tour_guides g USING(employee_id) WHERE a.account_id=id AND g.tour_id=p_tour_id) THEN RAISE EXCEPTION 'Тур не назначен гиду' USING ERRCODE='42501'; END IF;
END $$;
CREATE OR REPLACE FUNCTION get_guide_tours() RETURNS TABLE(tour_id integer,tour_name varchar,start_at timestamptz,end_at timestamptz,status tour_status,occupied bigint,capacity integer) LANGUAGE plpgsql VOLATILE SET search_path=pg_catalog,public AS $$
DECLARE id integer;
BEGIN
 id:=contour_require_actor('GUIDE');
 RETURN QUERY SELECT t.tour_id,t.name,t.start_at,t.end_at,t.status,get_occupied_seats(t.tour_id),t.capacity FROM accounts a JOIN tour_guides g ON g.employee_id=a.employee_id JOIN tours t ON t.tour_id=g.tour_id WHERE a.account_id=id AND t.status IN ('OPEN','IN_PROGRESS') AND t.end_at>contour_now() ORDER BY t.start_at,t.tour_id;
END $$;
CREATE OR REPLACE FUNCTION get_tour_program(p_tour_id integer) RETURNS TABLE(day_no integer,event_at timestamptz,event_type text,detail text) LANGUAGE plpgsql VOLATILE SET search_path=pg_catalog,public AS $$
BEGIN
 PERFORM contour_require_guide_tour(p_tour_id);
 RETURN QUERY WITH events AS (
 SELECT 'Трансфер'::text AS kind,x.departure_at AS ts,x.departure_point||' — '||x.arrival_point AS info,x.transfer_id AS id FROM transfers x WHERE x.tour_id=p_tour_id
 UNION ALL SELECT 'Экскурсия',x.start_at,x.name::text,x.excursion_id FROM excursions x JOIN tour_cities c USING(tour_city_id) WHERE c.tour_id=p_tour_id
 UNION ALL SELECT 'Заселение',h.check_in_date::timestamp AT TIME ZONE 'Europe/Moscow',h.name::text,h.hotel_id FROM hotels h JOIN tour_cities c USING(tour_city_id) WHERE c.tour_id=p_tour_id)
 SELECT (ev.ts AT TIME ZONE 'Europe/Moscow')::date-(t.start_at AT TIME ZONE 'Europe/Moscow')::date+1,ev.ts,ev.kind,ev.info FROM events ev CROSS JOIN tours t WHERE t.tour_id=p_tour_id ORDER BY ev.ts,ev.kind,ev.id;
END $$;
CREATE OR REPLACE FUNCTION get_guide_tourists(p_tour_id integer) RETURNS TABLE(tourist_id integer,booking_id integer,tourist_name text) LANGUAGE plpgsql VOLATILE SET search_path=pg_catalog,public AS $$
BEGIN
 PERFORM contour_require_guide_tour(p_tour_id);
 RETURN QUERY SELECT x.tourist_id,b.booking_id,concat_ws(' ',x.last_name,x.first_name,x.middle_name) FROM tourists x JOIN bookings b ON b.booking_id=x.booking_id WHERE b.tour_id=p_tour_id AND b.status IN ('PAID','COMPLETED') ORDER BY 3,x.tourist_id;
END $$;
-- Полуоткрытый интервал отчётов [from,to); финансы по дате подтверждения.
CREATE OR REPLACE FUNCTION contour_check_period(p_from timestamptz,p_to timestamptz) RETURNS void LANGUAGE plpgsql IMMUTABLE SET search_path=pg_catalog,public AS $$
BEGIN IF p_from IS NULL OR p_to IS NULL OR NOT isfinite(p_from) OR NOT isfinite(p_to) OR p_from>=p_to THEN RAISE EXCEPTION 'Недопустимый период'; END IF; END $$;
CREATE OR REPLACE FUNCTION get_financial_report(p_from timestamptz,p_to timestamptz) RETURNS TABLE(tour_id integer,tour_name varchar,receipts numeric,refunds_paid numeric,net_receipts numeric,refunds_pending numeric) LANGUAGE plpgsql VOLATILE SET search_path=pg_catalog,public AS $$
BEGIN
 PERFORM contour_require_staff(); PERFORM contour_check_period(p_from,p_to);
 RETURN QUERY WITH f AS (SELECT b.tour_id,
 coalesce(sum(p.amount) FILTER(WHERE p.operation_type<>'REFUND' AND p.confirmed_at>=p_from AND p.confirmed_at<p_to),0) AS inc,
 coalesce(sum(p.amount) FILTER(WHERE p.operation_type='REFUND' AND p.confirmed_at>=p_from AND p.confirmed_at<p_to),0) AS outflow,
 coalesce(sum(p.amount) FILTER(WHERE p.operation_type='REFUND' AND p.created_at<p_to AND (p.confirmed_at IS NULL OR p.confirmed_at>=p_to)),0) AS pending
 FROM bookings b JOIN payments p ON p.booking_id=b.booking_id GROUP BY b.tour_id)
 SELECT t.tour_id,t.name,coalesce(f.inc,0),coalesce(f.outflow,0),coalesce(f.inc,0)-coalesce(f.outflow,0),coalesce(f.pending,0) FROM tours t LEFT JOIN f ON f.tour_id=t.tour_id ORDER BY 5 DESC,t.tour_id;
END $$;
CREATE OR REPLACE FUNCTION get_cancellation_report(p_from timestamptz,p_to timestamptz) RETURNS TABLE(cause text,booking_count bigint,released_seats bigint) LANGUAGE plpgsql VOLATILE SET search_path=pg_catalog,public AS $$
BEGIN
 PERFORM contour_require_staff(); PERFORM contour_check_period(p_from,p_to);
 RETURN QUERY SELECT l.new_data->>'status',count(*),sum(b.tourists_count) FROM audit_logs l JOIN bookings b ON b.booking_id=l.entity_id WHERE l.entity_type='Booking' AND l.action_type='UPDATE' AND l.new_data->>'status' IN ('CANCELLED_CLIENT','CANCELLED_NONPAYMENT','CANCELLED_AGENCY') AND l.old_data->>'status' IS DISTINCT FROM l.new_data->>'status' AND l.created_at>=p_from AND l.created_at<p_to GROUP BY 1 ORDER BY 1;
END $$;
CREATE OR REPLACE FUNCTION get_conversion_report(p_from timestamptz,p_to timestamptz) RETURNS TABLE(manager_id integer,manager_name text,applications_count bigint,booked_count bigint,conversion_pct numeric) LANGUAGE plpgsql VOLATILE SET search_path=pg_catalog,public AS $$
BEGIN
 PERFORM contour_require_staff(); PERFORM contour_check_period(p_from,p_to);
 RETURN QUERY SELECT e.employee_id,concat_ws(' ',e.last_name,e.first_name,e.middle_name),count(a.application_id),count(b.booking_id),round(100.0*count(b.booking_id)/count(a.application_id),2) FROM employees e JOIN applications a ON a.manager_id=e.employee_id LEFT JOIN bookings b ON b.application_id=a.application_id AND b.created_at<p_to WHERE a.created_at>=p_from AND a.created_at<p_to GROUP BY e.employee_id ORDER BY 5 DESC,e.employee_id;
END $$;
CREATE OR REPLACE FUNCTION get_occupancy_report(p_from timestamptz,p_to timestamptz) RETURNS TABLE(tour_id integer,tour_name varchar,capacity integer,occupied bigint,free_seats bigint,occupancy_pct numeric) LANGUAGE plpgsql VOLATILE SET search_path=pg_catalog,public AS $$
BEGIN
 PERFORM contour_require_staff(); PERFORM contour_check_period(p_from,p_to);
 RETURN QUERY SELECT t.tour_id,t.name,t.capacity,get_occupied_seats(t.tour_id),get_available_seats(t.tour_id),get_tour_occupancy(t.tour_id) FROM tours t WHERE t.start_at>=p_from AND t.start_at<p_to ORDER BY t.start_at,t.tour_id;
END $$;
-- Общий аудит: только администратор. Снимки уже очищены триггером.
CREATE OR REPLACE FUNCTION get_audit_log(p_from timestamptz,p_to timestamptz,p_role text DEFAULT NULL,p_entity text DEFAULT NULL,p_booking integer DEFAULT NULL) RETURNS SETOF audit_logs LANGUAGE plpgsql VOLATILE SET search_path=pg_catalog,public AS $$
BEGIN
 PERFORM contour_require_actor('ADMIN'); PERFORM contour_check_period(p_from,p_to);
 RETURN QUERY SELECT l.* FROM audit_logs l WHERE l.created_at>=p_from AND l.created_at<p_to AND (p_role IS NULL OR l.actor_role=p_role) AND (p_entity IS NULL OR l.entity_type=p_entity) AND (p_booking IS NULL OR (l.entity_type='Booking' AND l.entity_id=p_booking) OR (l.entity_type IN ('Payment','Tourist') AND (l.old_data->>'booking_id'=p_booking::text OR l.new_data->>'booking_id'=p_booking::text))) ORDER BY l.created_at DESC,l.audit_id DESC;
END $$;
CREATE OR REPLACE FUNCTION get_pending_refunds() RETURNS TABLE(payment_id integer,booking_id integer,client_name text,tour_name varchar,amount numeric,created_at timestamptz) LANGUAGE plpgsql VOLATILE SET search_path=pg_catalog,public AS $$
BEGIN
 PERFORM contour_require_actor('ACCOUNTANT');
 RETURN QUERY SELECT p.payment_id,b.booking_id,concat_ws(' ',c.last_name,c.first_name,c.middle_name),t.name,p.amount,p.created_at FROM payments p JOIN bookings b ON b.booking_id=p.booking_id JOIN applications a ON a.application_id=b.application_id JOIN clients c ON c.client_id=a.client_id JOIN tours t ON t.tour_id=b.tour_id WHERE p.operation_type='REFUND' AND p.confirmed_at IS NULL ORDER BY p.created_at,p.payment_id;
END $$;
CREATE OR REPLACE FUNCTION get_new_applications() RETURNS TABLE(application_id integer,client_name text,manager_name text,preferred_country varchar,preferred_category tour_category,tourists_count integer,max_budget numeric) LANGUAGE plpgsql VOLATILE SET search_path=pg_catalog,public AS $$
BEGIN
 PERFORM contour_require_actor('MANAGER');
 RETURN QUERY SELECT a.application_id,concat_ws(' ',c.last_name,c.first_name,c.middle_name),concat_ws(' ',e.last_name,e.first_name,e.middle_name),a.preferred_country,a.preferred_category,a.tourists_count,a.max_budget FROM applications a JOIN clients c ON c.client_id=a.client_id JOIN employees e ON e.employee_id=a.manager_id WHERE get_application_status(a.application_id)='NEW' ORDER BY a.created_at,a.application_id;
END $$;
CREATE OR REPLACE FUNCTION get_staff_accounts() RETURNS TABLE(employee_id integer,employee_name text,role_name varchar,username varchar,is_active boolean) LANGUAGE plpgsql VOLATILE SET search_path=pg_catalog,public AS $$
BEGIN
 PERFORM contour_require_actor('ADMIN');
 RETURN QUERY SELECT e.employee_id,concat_ws(' ',e.last_name,e.first_name,e.middle_name),r.name,a.username,a.is_active FROM employees e LEFT JOIN accounts a ON a.employee_id=e.employee_id LEFT JOIN roles r ON r.role_id=a.role_id ORDER BY e.employee_id;
END $$;
-- Ролевая обёртка вокруг общего предиката просрочки для интерфейса.
CREATE OR REPLACE FUNCTION get_overdue_for_staff() RETURNS TABLE(booking_id integer,status booking_status,deadline timestamptz) LANGUAGE plpgsql VOLATILE SET search_path=pg_catalog,public AS $$
BEGIN
 PERFORM contour_require_staff();
 RETURN QUERY SELECT b.booking_id,b.status,CASE WHEN b.status='WAITING_BALANCE' THEN b.final_payment_deadline ELSE b.first_payment_deadline END FROM get_overdue_bookings(contour_now()) x JOIN bookings b ON b.booking_id=x.booking_id ORDER BY 3,b.booking_id;
END $$;

-- 05_procedures.sql
-- ConTour | ПР 8, этап 1. FR-04, FR-06: явные операции. COMMIT выполняет клиент.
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

-- 06_triggers.sql
-- ConTour | ПР 8, этап 1. Автоматические проверки и единый аудит.
-- Устанавливать после 04_functions.sql и 05_procedures.sql. Исторические данные не меняются.
SET LOCAL search_path=public;
CREATE OR REPLACE FUNCTION trg_contour_lock() RETURNS trigger LANGUAGE plpgsql SET search_path=pg_catalog,public AS $$ BEGIN PERFORM contour_write_lock(); RETURN NULL; END $$;
-- BR-01, BR-02, BR-03, BR-08: создание брони.
CREATE OR REPLACE FUNCTION trg_prepare_booking() RETURNS trigger LANGUAGE plpgsql SET search_path=pg_catalog,public AS $$
DECLARE a applications%ROWTYPE; t tours%ROWTYPE; d record; ts timestamptz:=contour_now();
BEGIN
 PERFORM contour_require_actor('MANAGER');
 SELECT * INTO a FROM applications WHERE application_id=NEW.application_id FOR UPDATE;
 IF NOT FOUND OR a.closed_at IS NOT NULL OR a.created_at>ts THEN RAISE EXCEPTION 'Заявка недоступна'; END IF;
 IF EXISTS(SELECT 1 FROM bookings WHERE application_id=a.application_id) THEN RAISE EXCEPTION 'По заявке уже есть бронь'; END IF;
 SELECT * INTO t FROM tours WHERE tour_id=NEW.tour_id FOR UPDATE;
 IF NOT FOUND OR t.status<>'OPEN' OR t.start_at<=ts THEN RAISE EXCEPTION 'Тур недоступен для бронирования'; END IF;
 IF NEW.tourists_count IS NULL OR NEW.tourists_count<=0 THEN RAISE EXCEPTION 'Количество мест должно быть положительным'; END IF;
 IF NEW.tourists_count>get_available_seats(t.tour_id) THEN RAISE EXCEPTION 'Недостаточно свободных мест'; END IF;
 SELECT * INTO d FROM calculate_payment_deadlines(ts,t.start_at);
 NEW.created_at:=ts; NEW.agreed_unit_price:=t.price_per_person; NEW.payment_mode:=d.mode;
 NEW.first_payment_deadline:=d.first_deadline; NEW.final_payment_deadline:=d.final_deadline;
 NEW.status:=CASE WHEN d.mode='FULL' THEN 'WAITING_FULL_PAYMENT'::booking_status ELSE 'WAITING_PREPAYMENT'::booking_status END;
 RETURN NEW;
END $$;
-- FR-06/07: единственная точка определения допустимости и типа поступления.
CREATE OR REPLACE FUNCTION trg_validate_payment() RETURNS trigger LANGUAGE plpgsql SET search_path=pg_catalog,public AS $$
DECLARE b bookings%ROWTYPE; t tours%ROWTYPE; total numeric; paid numeric; ts timestamptz:=contour_now();
BEGIN
 IF NEW.operation_type='REFUND' THEN
  SELECT * INTO b FROM bookings WHERE booking_id=NEW.booking_id FOR UPDATE;
  IF NOT FOUND OR b.status NOT IN ('CANCELLED_CLIENT','CANCELLED_AGENCY') THEN RAISE EXCEPTION 'Возврат недопустим'; END IF;
  IF b.status='CANCELLED_CLIENT' THEN PERFORM contour_require_actor('MANAGER'); ELSE PERFORM contour_require_actor('ADMIN'); END IF;
  SELECT created_at INTO ts FROM audit_logs WHERE entity_type='Booking' AND entity_id=b.booking_id AND action_type='UPDATE' AND new_data->>'status'=b.status::text ORDER BY audit_id DESC LIMIT 1;
  IF ts IS NULL OR NEW.amount IS DISTINCT FROM calculate_refund(b.booking_id,b.status,ts) OR EXISTS(SELECT 1 FROM payments WHERE booking_id=b.booking_id AND operation_type='REFUND') THEN RAISE EXCEPTION 'Недопустимая сумма или повторный возврат'; END IF;
  NEW.created_at:=ts; NEW.confirmed_at:=NULL; RETURN NEW;
 END IF;
 PERFORM contour_require_actor('ACCOUNTANT');
 SELECT * INTO b FROM bookings WHERE booking_id=NEW.booking_id FOR UPDATE;
 IF NOT FOUND OR b.status NOT IN ('WAITING_PREPAYMENT','WAITING_FULL_PAYMENT','WAITING_BALANCE') THEN RAISE EXCEPTION 'Бронь не ожидает оплату'; END IF;
 SELECT * INTO t FROM tours WHERE tour_id=b.tour_id;
 IF t.status<>'OPEN' OR ts>=t.start_at OR ts<b.created_at OR ts>(CASE WHEN b.status='WAITING_BALANCE' THEN b.final_payment_deadline ELSE b.first_payment_deadline END) THEN RAISE EXCEPTION 'Срок оплаты истёк или время операции недопустимо'; END IF;
 total:=get_booking_total(b.booking_id); paid:=get_paid_amount(b.booking_id);
 IF NEW.amount>total-paid THEN RAISE EXCEPTION 'Платёж превышает остаток'; END IF;
 IF paid=0 AND ((b.payment_mode='FULL' AND NEW.amount<>total) OR (b.payment_mode='STANDARD' AND NEW.amount<total*0.5)) THEN RAISE EXCEPTION 'Недостаточный первый взнос'; END IF;
 IF ts=b.final_payment_deadline AND paid+NEW.amount<>total THEN RAISE EXCEPTION 'К окончательному сроку требуется полная оплата'; END IF;
 NEW.operation_type:=CASE WHEN paid>0 THEN 'BALANCE_PAYMENT'::payment_type WHEN NEW.amount=total THEN 'FULL_PAYMENT'::payment_type ELSE 'PREPAYMENT'::payment_type END;
 NEW.created_at:=ts; NEW.confirmed_at:=ts;
 RETURN NEW;
END $$;
CREATE OR REPLACE FUNCTION trg_payment_status() RETURNS trigger LANGUAGE plpgsql SET search_path=pg_catalog,public AS $$
BEGIN
 IF NEW.operation_type<>'REFUND' THEN
 UPDATE bookings SET status=CASE WHEN get_remaining_amount(NEW.booking_id)=0 THEN 'PAID'::booking_status ELSE 'WAITING_BALANCE'::booking_status END WHERE booking_id=NEW.booking_id;
 END IF;
 RETURN NEW;
END $$;
-- Защита условий брони и переходов. Отмена/завершение добавляются на следующем этапе.
CREATE OR REPLACE FUNCTION trg_validate_booking_update() RETURNS trigger LANGUAGE plpgsql SET search_path=pg_catalog,public AS $$
DECLARE paid numeric; total numeric;
BEGIN
 IF TG_OP='DELETE' THEN RAISE EXCEPTION 'Удаление брони запрещено'; END IF;
 IF (to_jsonb(NEW)-'status') IS DISTINCT FROM (to_jsonb(OLD)-'status') THEN RAISE EXCEPTION 'Условия оформленной брони неизменяемы'; END IF;
 IF NEW.status=OLD.status THEN RETURN NEW; END IF;
 IF NEW.status='COMPLETED' THEN
  PERFORM contour_require_system();
  IF OLD.status<>'PAID' OR get_remaining_amount(OLD.booking_id)<>0 OR NOT EXISTS(SELECT 1 FROM tours WHERE tour_id=OLD.tour_id AND status='COMPLETED' AND end_at<=contour_now()) THEN RAISE EXCEPTION 'Недопустимое завершение брони'; END IF;
  RETURN NEW;
 END IF;
 IF NEW.status IN ('CANCELLED_CLIENT','CANCELLED_AGENCY','CANCELLED_NONPAYMENT') THEN
  IF OLD.status NOT IN ('WAITING_PREPAYMENT','WAITING_FULL_PAYMENT','WAITING_BALANCE','PAID') THEN RAISE EXCEPTION 'Недопустимый переход статуса'; END IF;
  IF NEW.status='CANCELLED_CLIENT' THEN
   PERFORM contour_require_actor('MANAGER');
   IF contour_now()>=(SELECT start_at FROM tours WHERE tour_id=OLD.tour_id) THEN RAISE EXCEPTION 'Тур уже начался'; END IF;
  ELSIF NEW.status='CANCELLED_AGENCY' THEN
   PERFORM contour_require_actor('ADMIN');
   IF NOT EXISTS(SELECT 1 FROM tours WHERE tour_id=OLD.tour_id AND status='CANCELLED') THEN RAISE EXCEPTION 'Тур не отменён'; END IF;
  ELSE
   PERFORM contour_require_system();
   IF NOT EXISTS(SELECT 1 FROM get_overdue_bookings(contour_now()) x WHERE x.booking_id=OLD.booking_id) THEN RAISE EXCEPTION 'Бронь не просрочена'; END IF;
  END IF;
  RETURN NEW;
 END IF;
 PERFORM contour_require_actor('ACCOUNTANT');
 paid:=get_paid_amount(OLD.booking_id); total:=get_booking_total(OLD.booking_id);
 IF NOT ((OLD.status IN ('WAITING_PREPAYMENT','WAITING_BALANCE') AND NEW.status='WAITING_BALANCE' AND paid>=total*0.5 AND paid<total) OR (OLD.status IN ('WAITING_PREPAYMENT','WAITING_FULL_PAYMENT','WAITING_BALANCE') AND NEW.status='PAID' AND paid=total)) THEN RAISE EXCEPTION 'Недопустимый переход статуса'; END IF;
 RETURN NEW;
END $$;
CREATE OR REPLACE FUNCTION trg_protect_payment() RETURNS trigger LANGUAGE plpgsql SET search_path=pg_catalog,public AS $$ BEGIN
 IF TG_OP='DELETE' THEN RAISE EXCEPTION 'Изменение и удаление финансовых записей запрещено'; END IF;
 IF OLD.operation_type<>'REFUND' OR OLD.confirmed_at IS NOT NULL OR NEW.confirmed_at IS NULL OR (to_jsonb(NEW)-'confirmed_at') IS DISTINCT FROM (to_jsonb(OLD)-'confirmed_at') THEN RAISE EXCEPTION 'Изменение и удаление финансовых записей запрещено'; END IF;
 PERFORM contour_require_actor('ACCOUNTANT');
 NEW.confirmed_at:=contour_now(); RETURN NEW;
END $$;
-- FR-16: один источник истории, снимки без паролей и паспортов.
CREATE OR REPLACE FUNCTION trg_audit_changes() RETURNS trigger LANGUAGE plpgsql SET search_path=pg_catalog,public AS $$
DECLARE o jsonb; n jsonb; actor integer; role_code text; ident integer; label text:=TG_ARGV[0]; key_name text:=TG_ARGV[1]; why text;
BEGIN
 IF TG_OP<>'INSERT' THEN o:=to_jsonb(OLD); END IF;
 IF TG_OP<>'DELETE' THEN n:=to_jsonb(NEW); END IF;
 IF TG_OP='UPDATE' AND o=n THEN RETURN NEW; END IF;
 IF nullif(current_setting('contour.actor_id',true),'') IS NULL AND TG_OP='UPDATE' AND ((label='Booking' AND n->>'status' IN ('CANCELLED_NONPAYMENT','COMPLETED')) OR (label='Tour' AND n->>'status' IN ('IN_PROGRESS','COMPLETED'))) THEN
  PERFORM contour_require_system(); actor:=NULL; role_code:=NULL;
 ELSE
  actor:=contour_require_actor();
  SELECT r.code INTO role_code FROM accounts a JOIN roles r USING(role_id) WHERE a.account_id=actor;
 END IF;
 ident:=(coalesce(n,o)->>key_name)::integer;
 IF label='Account' THEN o:=o-'password_hash'; n:=n-'password_hash'; END IF;
 IF label='Tourist' THEN
  o:=o-ARRAY['passport_country','passport_series','passport_number','passport_issue_date','passport_expiry_date','birth_date'];
  n:=n-ARRAY['passport_country','passport_series','passport_number','passport_issue_date','passport_expiry_date','birth_date'];
 END IF;
 why:=CASE WHEN label='Booking' AND TG_OP='UPDATE' AND o->>'status' IS DISTINCT FROM n->>'status' THEN CASE n->>'status' WHEN 'CANCELLED_CLIENT' THEN 'Отмена по инициативе клиента' WHEN 'CANCELLED_AGENCY' THEN 'Отмена тура агентством' WHEN 'CANCELLED_NONPAYMENT' THEN 'Истёк срок оплаты' WHEN 'COMPLETED' THEN 'Тур завершён' ELSE 'Изменение статуса после оплаты' END WHEN label IN ('Account','Tourist') AND TG_OP='UPDATE' AND o=n THEN 'Изменены защищённые сведения (значения скрыты)' END;
 INSERT INTO audit_logs(actor_account_id,actor_role,action_type,entity_type,entity_id,old_data,new_data,reason,created_at)
 VALUES(actor,role_code,TG_OP,label,ident,o,n,why,contour_now());
 IF TG_OP='DELETE' THEN RETURN OLD; END IF; RETURN NEW;
END $$;
CREATE OR REPLACE FUNCTION trg_protect_audit() RETURNS trigger LANGUAGE plpgsql SET search_path=pg_catalog,public AS $$ BEGIN RAISE EXCEPTION 'Изменение или удаление журнала запрещено'; END $$;
-- Блокировка BEFORE STATEMENT: все изменения сериализуются до блокировок отдельных строк.
DO $$ DECLARE x text; BEGIN
 FOREACH x IN ARRAY ARRAY['roles','employees','accounts','clients','tours','tour_cities','hotels','transfers','excursions','tour_guides','applications','bookings','tourists','payments','audit_logs'] LOOP
 EXECUTE format('DROP TRIGGER IF EXISTS ct00_lock ON %I',x);
 EXECUTE format('CREATE TRIGGER ct00_lock BEFORE INSERT OR UPDATE OR DELETE ON %I FOR EACH STATEMENT EXECUTE FUNCTION trg_contour_lock()',x);
 END LOOP;
END $$;
DO $$ DECLARE r record; BEGIN
 FOR r IN SELECT * FROM (VALUES ('roles','Role','role_id'),('employees','Employee','employee_id'),('accounts','Account','account_id'),('clients','Client','client_id'),('tours','Tour','tour_id'),('tour_cities','TourCity','tour_city_id'),('hotels','Hotel','hotel_id'),('transfers','Transfer','transfer_id'),('excursions','Excursion','excursion_id'),('tour_guides','TourGuide','tour_id'),('applications','Application','application_id'),('bookings','Booking','booking_id'),('tourists','Tourist','tourist_id'),('payments','Payment','payment_id')) AS v(tbl,label,pk) LOOP
 EXECUTE format('DROP TRIGGER IF EXISTS ct90_audit ON %I',r.tbl);
 EXECUTE format('CREATE TRIGGER ct90_audit AFTER INSERT OR UPDATE OR DELETE ON %I FOR EACH ROW EXECUTE FUNCTION trg_audit_changes(%L,%L)',r.tbl,r.label,r.pk);
 END LOOP;
END $$;
CREATE OR REPLACE TRIGGER ct10_prepare_booking BEFORE INSERT ON bookings FOR EACH ROW EXECUTE FUNCTION trg_prepare_booking();
CREATE OR REPLACE TRIGGER ct10_booking_update BEFORE UPDATE OR DELETE ON bookings FOR EACH ROW EXECUTE FUNCTION trg_validate_booking_update();
CREATE OR REPLACE TRIGGER ct10_payment_validate BEFORE INSERT ON payments FOR EACH ROW EXECUTE FUNCTION trg_validate_payment();
-- Название сортируется после аудита платежа: запись о платеже предшествует смене статуса.
CREATE OR REPLACE TRIGGER ct95_payment_status AFTER INSERT ON payments FOR EACH ROW EXECUTE FUNCTION trg_payment_status();
CREATE OR REPLACE TRIGGER ct10_payment_protect BEFORE UPDATE OR DELETE ON payments FOR EACH ROW EXECUTE FUNCTION trg_protect_payment();
CREATE OR REPLACE TRIGGER ct10_audit_protect BEFORE UPDATE OR DELETE OR TRUNCATE ON audit_logs FOR EACH STATEMENT EXECUTE FUNCTION trg_protect_audit();
-- BR-04: после аудита перехода создаётся ровно одно обязательство возврата.
CREATE OR REPLACE FUNCTION trg_booking_refund() RETURNS trigger LANGUAGE plpgsql SET search_path=pg_catalog,public AS $$
DECLARE ts timestamptz; v numeric;
BEGIN
 IF NEW.status IS DISTINCT FROM OLD.status AND NEW.status IN ('CANCELLED_CLIENT','CANCELLED_AGENCY') THEN
  SELECT created_at INTO ts FROM audit_logs WHERE entity_type='Booking' AND entity_id=NEW.booking_id AND action_type='UPDATE' AND new_data->>'status'=NEW.status::text ORDER BY audit_id DESC LIMIT 1;
  v:=calculate_refund(NEW.booking_id,NEW.status,ts);
  IF v>0 THEN INSERT INTO payments(booking_id,operation_type,amount) VALUES(NEW.booking_id,'REFUND',v); END IF;
 END IF;
 RETURN NEW;
END $$;
CREATE OR REPLACE TRIGGER ct95_booking_refund AFTER UPDATE ON bookings FOR EACH ROW EXECUTE FUNCTION trg_booking_refund();
-- FR-12: отмена тура и всех активных броней — одна транзакция.
CREATE OR REPLACE FUNCTION trg_cancel_tour_bookings() RETURNS trigger LANGUAGE plpgsql SET search_path=pg_catalog,public AS $$
BEGIN
 IF NEW.status='CANCELLED' AND OLD.status IS DISTINCT FROM NEW.status THEN
  UPDATE bookings SET status='CANCELLED_AGENCY' WHERE tour_id=NEW.tour_id AND status IN ('WAITING_PREPAYMENT','WAITING_FULL_PAYMENT','WAITING_BALANCE','PAID');
 END IF;
 RETURN NEW;
END $$;
CREATE OR REPLACE TRIGGER ct95_cancel_tour AFTER UPDATE ON tours FOR EACH ROW EXECUTE FUNCTION trg_cancel_tour_bookings();

-- FR-11: создание черновика и переходы состояния тура.
CREATE OR REPLACE FUNCTION trg_core_tour_update() RETURNS trigger LANGUAGE plpgsql SET search_path=pg_catalog,public AS $$
DECLARE r record; ts timestamptz:=contour_now();
BEGIN
 IF TG_OP='INSERT' THEN
  PERFORM contour_require_actor('ADMIN');
  IF NEW.status<>'DRAFT' OR NEW.start_at<=ts THEN RAISE EXCEPTION 'Новый тур должен быть будущим черновиком'; END IF;
  RETURN NEW;
 END IF;
 IF NEW.status IS DISTINCT FROM OLD.status AND NEW.status IN ('IN_PROGRESS','COMPLETED') THEN PERFORM contour_require_system();
 ELSE PERFORM contour_require_actor('ADMIN'); END IF;
 IF OLD.status IN ('COMPLETED','CANCELLED') THEN RAISE EXCEPTION 'Исторический тур неизменяем'; END IF;
 IF NEW.capacity IS DISTINCT FROM OLD.capacity AND NEW.capacity<get_occupied_seats(OLD.tour_id) THEN RAISE EXCEPTION 'Недопустимое изменение вместимости'; END IF;
 IF (NEW.start_at,NEW.end_at) IS DISTINCT FROM (OLD.start_at,OLD.end_at) THEN
  IF EXISTS(SELECT 1 FROM bookings WHERE tour_id=OLD.tour_id) THEN RAISE EXCEPTION 'Даты тура с бронями неизменяемы'; END IF;
  IF OLD.status NOT IN ('DRAFT','OPEN') OR NEW.start_at<=ts THEN RAISE EXCEPTION 'Недопустимое изменение дат'; END IF;
  IF EXISTS(SELECT 1 FROM tour_guides g WHERE g.tour_id=OLD.tour_id AND guide_has_conflict(g.employee_id,OLD.tour_id,NEW.start_at,NEW.end_at)) THEN RAISE EXCEPTION 'Пересечение назначений гида'; END IF;
  IF EXISTS(SELECT 1 FROM transfers x WHERE x.tour_id=OLD.tour_id AND (x.departure_at<NEW.start_at OR x.arrival_at>NEW.end_at)) OR EXISTS(SELECT 1 FROM excursions x JOIN tour_cities c USING(tour_city_id) WHERE c.tour_id=OLD.tour_id AND (x.start_at<NEW.start_at OR x.end_at>NEW.end_at)) OR EXISTS(SELECT 1 FROM hotels x JOIN tour_cities c USING(tour_city_id) WHERE c.tour_id=OLD.tour_id AND (x.check_in_date<(NEW.start_at AT TIME ZONE 'Europe/Moscow')::date OR x.check_out_date>(NEW.end_at AT TIME ZONE 'Europe/Moscow')::date)) THEN RAISE EXCEPTION 'Маршрут выходит за период тура'; END IF;
 END IF;
 IF NEW.status IS DISTINCT FROM OLD.status THEN
  IF (to_jsonb(NEW)-'status') IS DISTINCT FROM (to_jsonb(OLD)-'status') THEN RAISE EXCEPTION 'Меняйте статус отдельной операцией'; END IF;
  SELECT * INTO r FROM get_tour_readiness(OLD.tour_id);
  IF OLD.status='DRAFT' AND NEW.status='OPEN' THEN
   IF ts>=OLD.start_at OR NOT r.has_route OR NOT r.has_guide THEN RAISE EXCEPTION 'Тур не готов к открытию'; END IF;
  ELSIF OLD.status='OPEN' AND NEW.status='IN_PROGRESS' THEN
   IF ts<OLD.start_at OR ts>=OLD.end_at OR NOT r.has_route OR NOT r.has_guide OR r.unpaid_bookings>0 OR r.incomplete_bookings>0 THEN RAISE EXCEPTION 'Тур не готов к началу'; END IF;
  ELSIF OLD.status='IN_PROGRESS' AND NEW.status='COMPLETED' THEN
   IF ts<OLD.end_at THEN RAISE EXCEPTION 'Тур ещё не завершился'; END IF;
  -- Если фактический старт не зарегистрирован, администратор может отменить несостоявшийся OPEN-тур.
  ELSIF NEW.status='CANCELLED' AND (OLD.status='OPEN' OR (OLD.status='DRAFT' AND ts<OLD.start_at)) THEN NULL;
  ELSE RAISE EXCEPTION 'Недопустимый переход статуса тура'; END IF;
 END IF;
 RETURN NEW;
END $$;
CREATE OR REPLACE TRIGGER ct10_tour_update BEFORE INSERT OR UPDATE ON tours FOR EACH ROW EXECUTE FUNCTION trg_core_tour_update();
-- FR-11: завершение оплаченных броней после завершения тура.
CREATE OR REPLACE FUNCTION trg_complete_tour_bookings() RETURNS trigger LANGUAGE plpgsql SET search_path=pg_catalog,public AS $$
BEGIN
 IF NEW.status='COMPLETED' AND OLD.status IS DISTINCT FROM NEW.status THEN
 UPDATE bookings SET status='COMPLETED' WHERE tour_id=NEW.tour_id AND status='PAID'; END IF;
 RETURN NEW;
END $$;
CREATE OR REPLACE TRIGGER ct96_complete_tour AFTER UPDATE ON tours FOR EACH ROW EXECUTE FUNCTION trg_complete_tour_bookings();
-- FR-11: назначение гида и защита последнего назначения открытого тура.
CREATE OR REPLACE FUNCTION trg_validate_guide_assignment() RETURNS trigger LANGUAGE plpgsql SET search_path=pg_catalog,public AS $$
DECLARE t tours%ROWTYPE; id integer;
BEGIN
 PERFORM contour_require_actor('ADMIN');
 IF TG_OP='UPDATE' THEN RAISE EXCEPTION 'Назначение меняется удалением и созданием'; END IF;
 id:=CASE WHEN TG_OP='DELETE' THEN OLD.tour_id ELSE NEW.tour_id END;
 SELECT * INTO t FROM tours WHERE tour_id=id;
 IF NOT FOUND OR t.status NOT IN ('DRAFT','OPEN') OR t.start_at<=contour_now() THEN RAISE EXCEPTION 'Изменение назначения недоступно'; END IF;
 IF TG_OP='DELETE' THEN
 IF t.status='OPEN' AND NOT EXISTS(SELECT 1 FROM tour_guides g JOIN accounts a USING(employee_id) JOIN roles r USING(role_id) WHERE g.tour_id=id AND g.employee_id<>OLD.employee_id AND a.is_active AND r.code='GUIDE') THEN RAISE EXCEPTION 'Нельзя снять последнего гида'; END IF;
 RETURN OLD; END IF;
 IF NOT EXISTS(SELECT 1 FROM accounts a JOIN roles r USING(role_id) WHERE a.employee_id=NEW.employee_id AND a.is_active AND r.code='GUIDE') THEN RAISE EXCEPTION 'Сотрудник не является активным гидом'; END IF;
 IF guide_has_conflict(NEW.employee_id,id,t.start_at,t.end_at) THEN RAISE EXCEPTION 'Пересечение назначений гида'; END IF;
 NEW.assigned_at:=contour_now(); RETURN NEW;
END $$;
CREATE OR REPLACE TRIGGER ct10_guide_validate BEFORE INSERT OR UPDATE OR DELETE ON tour_guides FOR EACH ROW EXECUTE FUNCTION trg_validate_guide_assignment();
-- FR-11: элементы маршрута, включая защиту родительской связи.
CREATE OR REPLACE FUNCTION trg_validate_itinerary() RETURNS trigger LANGUAGE plpgsql SET search_path=pg_catalog,public AS $$
DECLARE j jsonb; o jsonb; t tours%ROWTYPE; id integer;
BEGIN
 PERFORM contour_require_actor('ADMIN');
 j:=CASE WHEN TG_OP='DELETE' THEN to_jsonb(OLD) ELSE to_jsonb(NEW) END;
 IF TG_OP='UPDATE' THEN o:=to_jsonb(OLD);
 IF j->TG_ARGV[0] IS DISTINCT FROM o->TG_ARGV[0] THEN RAISE EXCEPTION 'Перенос элемента маршрута запрещён'; END IF; END IF;
 IF TG_TABLE_NAME IN ('tour_cities','transfers') THEN id:=(j->>'tour_id')::integer;
 ELSE SELECT tour_id INTO id FROM tour_cities WHERE tour_city_id=(j->>'tour_city_id')::integer; END IF;
 SELECT * INTO t FROM tours WHERE tour_id=id;
 IF NOT FOUND OR t.status NOT IN ('DRAFT','OPEN') OR t.start_at<=contour_now() THEN RAISE EXCEPTION 'Изменение маршрута недоступно'; END IF;
 IF TG_OP='DELETE' THEN
 IF TG_TABLE_NAME='tour_cities' AND t.status='OPEN' AND NOT EXISTS(SELECT 1 FROM tour_cities WHERE tour_id=id AND tour_city_id<>(j->>'tour_city_id')::integer) THEN RAISE EXCEPTION 'Нельзя удалить последний город'; END IF;
 RETURN OLD; END IF;
 IF TG_TABLE_NAME='hotels' AND ((j->>'check_in_date')::date<(t.start_at AT TIME ZONE 'Europe/Moscow')::date OR (j->>'check_out_date')::date>(t.end_at AT TIME ZONE 'Europe/Moscow')::date) OR TG_TABLE_NAME='transfers' AND ((j->>'departure_at')::timestamptz<t.start_at OR (j->>'arrival_at')::timestamptz>t.end_at) OR TG_TABLE_NAME='excursions' AND ((j->>'start_at')::timestamptz<t.start_at OR (j->>'end_at')::timestamptz>t.end_at) THEN RAISE EXCEPTION 'Маршрут выходит за период тура'; END IF;
 RETURN NEW;
END $$;
CREATE OR REPLACE TRIGGER ct10_itinerary BEFORE INSERT OR UPDATE OR DELETE ON tour_cities FOR EACH ROW EXECUTE FUNCTION trg_validate_itinerary('tour_id');
CREATE OR REPLACE TRIGGER ct10_itinerary BEFORE INSERT OR UPDATE OR DELETE ON transfers FOR EACH ROW EXECUTE FUNCTION trg_validate_itinerary('tour_id');
CREATE OR REPLACE TRIGGER ct10_itinerary BEFORE INSERT OR UPDATE OR DELETE ON hotels FOR EACH ROW EXECUTE FUNCTION trg_validate_itinerary('tour_city_id');
CREATE OR REPLACE TRIGGER ct10_itinerary BEFORE INSERT OR UPDATE OR DELETE ON excursions FOR EACH ROW EXECUTE FUNCTION trg_validate_itinerary('tour_city_id');

-- FR-01/02/15/17: защита операций CRUD. Роли справочника фиксированы.
CREATE OR REPLACE FUNCTION trg_validate_application() RETURNS trigger LANGUAGE plpgsql SET search_path=pg_catalog,public AS $$
BEGIN
 PERFORM contour_require_actor('MANAGER');
 IF TG_OP='DELETE' THEN RAISE EXCEPTION 'Удаление заявки запрещено'; END IF;
 IF TG_OP='UPDATE' THEN
  IF NEW.application_id<>OLD.application_id OR NEW.client_id<>OLD.client_id OR NEW.created_at<>OLD.created_at THEN RAISE EXCEPTION 'Идентификатор, клиент и дата заявки неизменяемы'; END IF;
  IF OLD.closed_at IS NOT NULL OR EXISTS(SELECT 1 FROM bookings b WHERE b.application_id=OLD.application_id) THEN RAISE EXCEPTION 'Обработанная или закрытая заявка неизменяема'; END IF;
 END IF;
 IF NOT EXISTS(SELECT 1 FROM accounts a JOIN roles r USING(role_id) WHERE a.employee_id=NEW.manager_id AND a.is_active AND r.code='MANAGER') THEN RAISE EXCEPTION 'Ответственный должен быть активным менеджером'; END IF;
 IF TG_OP='INSERT' THEN
  NEW.created_at:=contour_now(); IF NEW.closed_at IS NOT NULL THEN RAISE EXCEPTION 'Новая заявка не может быть закрыта'; END IF;
 ELSIF NEW.closed_at IS NOT NULL THEN NEW.closed_at:=contour_now(); END IF;
 RETURN NEW;
END $$;
CREATE OR REPLACE TRIGGER ct10_application_validate BEFORE INSERT OR UPDATE OR DELETE ON applications FOR EACH ROW EXECUTE FUNCTION trg_validate_application();
CREATE OR REPLACE FUNCTION trg_validate_tourist() RETURNS trigger LANGUAGE plpgsql SET search_path=pg_catalog,public AS $$
DECLARE b bookings%ROWTYPE; t tours%ROWTYPE; id integer; today_date date;
BEGIN
 PERFORM contour_require_actor('MANAGER');
 id:=CASE WHEN TG_OP='DELETE' THEN OLD.booking_id ELSE NEW.booking_id END;
 SELECT * INTO b FROM bookings WHERE booking_id=id;
 SELECT * INTO t FROM tours WHERE tour_id=b.tour_id;
 IF b.booking_id IS NULL OR b.status NOT IN ('WAITING_PREPAYMENT','WAITING_FULL_PAYMENT','WAITING_BALANCE','PAID') OR t.status<>'OPEN' OR contour_now()>=t.start_at THEN RAISE EXCEPTION 'Изменение списка туристов недоступно'; END IF;
 IF TG_OP='DELETE' THEN RETURN OLD; END IF;
 IF TG_OP='UPDATE' AND (NEW.booking_id<>OLD.booking_id OR NEW.tourist_id<>OLD.tourist_id) THEN RAISE EXCEPTION 'Перенос туриста запрещён'; END IF;
 IF TG_OP='INSERT' AND (SELECT count(*) FROM tourists x WHERE x.booking_id=id)>=b.tourists_count THEN RAISE EXCEPTION 'Количество туристов превышает число мест'; END IF;
 today_date:=(contour_now() AT TIME ZONE 'Europe/Moscow')::date;
 IF NEW.birth_date>today_date OR NEW.passport_issue_date>today_date OR NOT isfinite(NEW.birth_date) OR NOT isfinite(NEW.passport_issue_date) THEN RAISE EXCEPTION 'Дата рождения или выдачи паспорта недопустима'; END IF;
 RETURN NEW;
END $$;
CREATE OR REPLACE TRIGGER ct10_tourist_validate BEFORE INSERT OR UPDATE OR DELETE ON tourists FOR EACH ROW EXECUTE FUNCTION trg_validate_tourist();
CREATE OR REPLACE FUNCTION trg_validate_account() RETURNS trigger LANGUAGE plpgsql SET search_path=pg_catalog,public AS $$
DECLARE actor integer; old_role text; new_role text;
BEGIN
 actor:=contour_require_actor('ADMIN');
 IF TG_OP='DELETE' THEN RAISE EXCEPTION 'Удаление аккаунта запрещено'; END IF;
 -- Форматы Werkzeug, применяемые backend: PBKDF2-SHA256 либо scrypt. Проверка формата не является проверкой пароля.
 IF NEW.password_hash IS NULL OR NOT (NEW.password_hash ~ '^pbkdf2:sha256:[1-9][0-9]*[$][A-Za-z0-9]+[$][0-9a-f]{64}$' OR NEW.password_hash ~ '^scrypt:[1-9][0-9]*:[1-9][0-9]*:[1-9][0-9]*[$][A-Za-z0-9]+[$][0-9a-f]{128}$') THEN RAISE EXCEPTION 'Требуется хэш пароля Werkzeug'; END IF;
 IF TG_OP='INSERT' THEN NEW.created_at:=contour_now(); RETURN NEW; END IF;
 IF (NEW.account_id,NEW.employee_id,NEW.created_at) IS DISTINCT FROM (OLD.account_id,OLD.employee_id,OLD.created_at) THEN RAISE EXCEPTION 'Идентичность аккаунта неизменяема'; END IF;
 SELECT code INTO old_role FROM roles WHERE role_id=OLD.role_id;
 SELECT code INTO new_role FROM roles WHERE role_id=NEW.role_id;
 IF OLD.account_id=actor AND (NOT NEW.is_active OR NEW.role_id<>OLD.role_id) THEN RAISE EXCEPTION 'Нельзя блокировать себя или менять собственную роль'; END IF;
 IF old_role='GUIDE' AND (NOT NEW.is_active OR new_role IS DISTINCT FROM old_role) AND EXISTS(SELECT 1 FROM tour_guides g JOIN tours t USING(tour_id) WHERE g.employee_id=OLD.employee_id AND t.status IN ('DRAFT','OPEN','IN_PROGRESS')) THEN RAISE EXCEPTION 'Сначала снимите действующие назначения гида'; END IF;
 IF old_role='MANAGER' AND (NOT NEW.is_active OR new_role IS DISTINCT FROM old_role) AND EXISTS(SELECT 1 FROM applications a WHERE a.manager_id=OLD.employee_id AND a.closed_at IS NULL AND NOT EXISTS(SELECT 1 FROM bookings b WHERE b.application_id=a.application_id)) THEN RAISE EXCEPTION 'Сначала переназначьте открытые заявки менеджера'; END IF;
 RETURN NEW;
END $$;
CREATE OR REPLACE TRIGGER ct10_account_validate BEFORE INSERT OR UPDATE OR DELETE ON accounts FOR EACH ROW EXECUTE FUNCTION trg_validate_account();
CREATE OR REPLACE FUNCTION trg_protect_master() RETURNS trigger LANGUAGE plpgsql SET search_path=pg_catalog,public AS $$
DECLARE j jsonb; o jsonb;
BEGIN
 IF TG_TABLE_NAME='roles' THEN RAISE EXCEPTION 'Справочник ролей фиксирован'; END IF;
 IF TG_TABLE_NAME='clients' THEN PERFORM contour_require_actor('MANAGER'); ELSE PERFORM contour_require_actor('ADMIN'); END IF;
 IF TG_OP='DELETE' THEN RAISE EXCEPTION 'Удаление исторически значимых записей запрещено'; END IF;
 IF TG_OP='UPDATE' THEN j:=to_jsonb(NEW); o:=to_jsonb(OLD); IF j->TG_ARGV[0] IS DISTINCT FROM o->TG_ARGV[0] OR j->'created_at' IS DISTINCT FROM o->'created_at' THEN RAISE EXCEPTION 'Идентификатор и дата создания неизменяемы'; END IF; END IF;
 IF TG_OP='INSERT' AND TG_TABLE_NAME='clients' THEN NEW.created_at:=contour_now(); END IF;
 RETURN NEW;
END $$;
CREATE OR REPLACE TRIGGER ct10_master BEFORE INSERT OR UPDATE OR DELETE ON clients FOR EACH ROW EXECUTE FUNCTION trg_protect_master('client_id');
CREATE OR REPLACE TRIGGER ct10_master BEFORE INSERT OR UPDATE OR DELETE ON employees FOR EACH ROW EXECUTE FUNCTION trg_protect_master('employee_id');
CREATE OR REPLACE TRIGGER ct10_master BEFORE INSERT OR UPDATE OR DELETE ON roles FOR EACH ROW EXECUTE FUNCTION trg_protect_master('role_id');
CREATE OR REPLACE FUNCTION trg_protect_tour_delete() RETURNS trigger LANGUAGE plpgsql SET search_path=pg_catalog,public AS $$
BEGIN
 PERFORM contour_require_actor('ADMIN');
 IF OLD.status<>'DRAFT' OR EXISTS(SELECT 1 FROM bookings b WHERE b.tour_id=OLD.tour_id) THEN RAISE EXCEPTION 'Удаление тура запрещено'; END IF;
 RETURN OLD;
END $$;
CREATE OR REPLACE TRIGGER ct10_tour_delete BEFORE DELETE ON tours FOR EACH ROW EXECUTE FUNCTION trg_protect_tour_delete();
-- Защита журнала от прямой подделки DML. LOGIN/LOGOUT — доверенный вызов backend.
CREATE OR REPLACE FUNCTION trg_audit_insert_guard() RETURNS trigger LANGUAGE plpgsql SET search_path=pg_catalog,public AS $$
DECLARE id integer; code_value text;
BEGIN
 IF pg_trigger_depth()>1 THEN RETURN NEW; END IF;
 IF NEW.action_type NOT IN ('LOGIN','LOGOUT') THEN RAISE EXCEPTION 'Прямая запись аудита запрещена'; END IF;
 id:=contour_require_actor(); SELECT r.code INTO code_value FROM accounts a JOIN roles r USING(role_id) WHERE a.account_id=id;
 IF NEW.actor_account_id IS DISTINCT FROM id OR NEW.actor_role IS DISTINCT FROM code_value OR NEW.entity_type<>'Account' OR NEW.entity_id<>id OR NEW.old_data IS NOT NULL OR NEW.new_data IS NOT NULL OR NEW.reason IS NOT NULL THEN RAISE EXCEPTION 'Недопустимое событие авторизации'; END IF;
 NEW.created_at:=contour_now(); RETURN NEW;
END $$;
CREATE OR REPLACE TRIGGER ct10_audit_insert BEFORE INSERT ON audit_logs FOR EACH ROW EXECUTE FUNCTION trg_audit_insert_guard();
-- TRUNCATE обходит построчные DELETE-триггеры: запрещаем для всех операционных таблиц.
CREATE OR REPLACE FUNCTION trg_protect_truncate() RETURNS trigger LANGUAGE plpgsql SET search_path=pg_catalog,public AS $$ BEGIN RAISE EXCEPTION 'TRUNCATE запрещён для данных ConTour'; END $$;
DO $$ DECLARE x text; BEGIN
 FOREACH x IN ARRAY ARRAY['roles','employees','accounts','clients','tours','tour_cities','hotels','transfers','excursions','tour_guides','applications','bookings','tourists','payments'] LOOP
 EXECUTE format('CREATE OR REPLACE TRIGGER ct10_truncate BEFORE TRUNCATE ON %I FOR EACH STATEMENT EXECUTE FUNCTION trg_protect_truncate()',x);
 END LOOP;
END $$;
CREATE OR REPLACE FUNCTION trg_protect_identity() RETURNS trigger LANGUAGE plpgsql SET search_path=pg_catalog,public AS $$
BEGIN
 IF to_jsonb(NEW)->TG_ARGV[0] IS DISTINCT FROM to_jsonb(OLD)->TG_ARGV[0] THEN RAISE EXCEPTION 'Идентификатор объекта неизменяем'; END IF;
 RETURN NEW;
END $$;
DO $$ DECLARE r record; BEGIN
 FOR r IN SELECT * FROM (VALUES ('tours','tour_id'),('tour_cities','tour_city_id'),('hotels','hotel_id'),('transfers','transfer_id'),('excursions','excursion_id')) AS v(tbl,pk) LOOP
 EXECUTE format('CREATE OR REPLACE TRIGGER ct05_identity BEFORE UPDATE ON %I FOR EACH ROW EXECUTE FUNCTION trg_protect_identity(%L)',r.tbl,r.pk);
 END LOOP;
END $$;

COMMIT;
