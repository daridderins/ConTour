-- ConTour | ПР 8, этап 1. Вычисления и контекст операции.
BEGIN;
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
COMMIT;
