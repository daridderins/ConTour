-- ConTour | ПР 9. Установка модели доступа PostgreSQL 17.
-- Запуск целиком от postgres, на contour_pr9_check, затем на contour.
-- Не изменяет 15 предметных таблиц и их содержимое. Добавляет техническую схему.
BEGIN;
SET LOCAL search_path=pg_catalog,public,pg_temp;
DO $guard$ BEGIN
 IF current_database() NOT IN ('contour','contour_pr9_check') THEN RAISE EXCEPTION 'Допустимы только contour и contour_pr9_check'; END IF;
 IF NOT (SELECT rolsuper FROM pg_roles WHERE rolname=session_user) THEN RAISE EXCEPTION 'Установщик требует postgres / суперпользователя'; END IF;
 IF (SELECT count(*) FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace WHERE n.nspname='public' AND c.relkind='r')<>15 OR EXISTS(SELECT 1 FROM unnest(ARRAY['roles', 'employees', 'accounts', 'clients', 'applications', 'tours', 'tour_cities', 'hotels', 'transfers', 'excursions', 'tour_guides', 'bookings', 'tourists', 'payments', 'audit_logs']) t(name) WHERE to_regclass('public.'||name) IS NULL) OR to_regprocedure('public.create_booking(integer,integer,integer,integer)') IS NULL OR to_regprocedure('public.cancel_unstarted_tour(integer,boolean)') IS NULL THEN RAISE EXCEPTION 'Сначала установите полную схему и финальную ПР 8'; END IF;
END $guard$;
-- Групповые роли NOLOGIN, отдельный LOGIN для каждого пула backend.
-- Пароли намеренно отсутствуют; при повторном запуске существующие пароли не меняются.
DO $roles$ DECLARE r text; BEGIN
 FOREACH r IN ARRAY ARRAY['contour_owner', 'contour_manager', 'contour_accountant', 'contour_guide', 'contour_admin', 'contour_system', 'contour_auth'] LOOP
  IF NOT EXISTS(SELECT 1 FROM pg_roles WHERE rolname=r) THEN EXECUTE format('CREATE ROLE %I NOLOGIN',r); END IF;
  EXECUTE format('ALTER ROLE %I NOLOGIN NOINHERIT NOSUPERUSER NOCREATEDB NOCREATEROLE NOREPLICATION NOBYPASSRLS',r);
 END LOOP;
 FOREACH r IN ARRAY ARRAY['contour_login_manager', 'contour_login_accountant', 'contour_login_guide', 'contour_login_admin', 'contour_login_system', 'contour_login_auth'] LOOP
  IF NOT EXISTS(SELECT 1 FROM pg_roles WHERE rolname=r) THEN EXECUTE format('CREATE ROLE %I LOGIN PASSWORD NULL',r); END IF;
  EXECUTE format('ALTER ROLE %I LOGIN INHERIT NOSUPERUSER NOCREATEDB NOCREATEROLE NOREPLICATION NOBYPASSRLS',r);
 END LOOP;
END $roles$;
-- Роли существуют на уровне экземпляра; эти имена зарезервированы для ConTour.
DO $members$ BEGIN
 IF EXISTS(SELECT 1 FROM pg_auth_members m JOIN pg_roles a ON a.oid=m.member JOIN pg_roles b ON b.oid=m.roleid WHERE a.rolname=ANY(ARRAY['contour_owner', 'contour_manager', 'contour_accountant', 'contour_guide', 'contour_admin', 'contour_system', 'contour_auth', 'contour_login_manager', 'contour_login_accountant', 'contour_login_guide', 'contour_login_admin', 'contour_login_system', 'contour_login_auth']) AND NOT (a.rolname=ANY(ARRAY['contour_login_manager', 'contour_login_accountant', 'contour_login_guide', 'contour_login_admin', 'contour_login_system', 'contour_login_auth']) AND b.rolname=replace(a.rolname,'contour_login_','contour_'))) THEN RAISE EXCEPTION 'У ролей ConTour обнаружено постороннее членство. Устраните его вручную'; END IF;
 IF EXISTS(SELECT 1 FROM pg_auth_members m JOIN pg_roles a ON a.oid=m.member JOIN pg_roles b ON b.oid=m.roleid WHERE b.rolname=ANY(ARRAY['contour_owner', 'contour_manager', 'contour_accountant', 'contour_guide', 'contour_admin', 'contour_system', 'contour_auth', 'contour_login_manager', 'contour_login_accountant', 'contour_login_guide', 'contour_login_admin', 'contour_login_system', 'contour_login_auth']) AND NOT (a.rolname=ANY(ARRAY['contour_login_manager', 'contour_login_accountant', 'contour_login_guide', 'contour_login_admin', 'contour_login_system', 'contour_login_auth']) AND b.rolname=replace(a.rolname,'contour_login_','contour_'))) THEN RAISE EXCEPTION 'Посторонний получатель роли ConTour. Проверьте pg_auth_members'; END IF;
END $members$;
GRANT contour_manager TO contour_login_manager WITH ADMIN FALSE;
GRANT contour_manager TO contour_login_manager WITH INHERIT TRUE;
GRANT contour_manager TO contour_login_manager WITH SET TRUE;
GRANT contour_accountant TO contour_login_accountant WITH ADMIN FALSE;
GRANT contour_accountant TO contour_login_accountant WITH INHERIT TRUE;
GRANT contour_accountant TO contour_login_accountant WITH SET TRUE;
GRANT contour_guide TO contour_login_guide WITH ADMIN FALSE;
GRANT contour_guide TO contour_login_guide WITH INHERIT TRUE;
GRANT contour_guide TO contour_login_guide WITH SET TRUE;
GRANT contour_admin TO contour_login_admin WITH ADMIN FALSE;
GRANT contour_admin TO contour_login_admin WITH INHERIT TRUE;
GRANT contour_admin TO contour_login_admin WITH SET TRUE;
GRANT contour_system TO contour_login_system WITH ADMIN FALSE;
GRANT contour_system TO contour_login_system WITH INHERIT TRUE;
GRANT contour_system TO contour_login_system WITH SET TRUE;
GRANT contour_auth TO contour_login_auth WITH ADMIN FALSE;
GRANT contour_auth TO contour_login_auth WITH INHERIT TRUE;
GRANT contour_auth TO contour_login_auth WITH SET TRUE;

-- Ограничения действуют в текущей БД; другие учебные базы не изменяются.
DO $db$ BEGIN
 EXECUTE format('REVOKE ALL PRIVILEGES ON DATABASE %I FROM PUBLIC, contour_manager, contour_accountant, contour_guide, contour_admin, contour_system, contour_auth, contour_login_manager, contour_login_accountant, contour_login_guide, contour_login_admin, contour_login_system, contour_login_auth',current_database());
 EXECUTE format('GRANT CONNECT ON DATABASE %I TO contour_manager, contour_accountant, contour_guide, contour_admin, contour_system, contour_auth',current_database());
END $db$;
ALTER SCHEMA public OWNER TO contour_owner;
REVOKE ALL ON SCHEMA public FROM PUBLIC, contour_manager, contour_accountant, contour_guide, contour_admin, contour_system, contour_auth, contour_login_manager, contour_login_accountant, contour_login_guide, contour_login_admin, contour_login_system, contour_login_auth;
GRANT USAGE ON SCHEMA public TO contour_manager, contour_accountant, contour_guide, contour_admin, contour_system, contour_auth;
-- Технические токены, хранящиеся отдельно от предметных данных.
CREATE SCHEMA IF NOT EXISTS contour_security AUTHORIZATION contour_owner;
ALTER SCHEMA contour_security OWNER TO contour_owner;
REVOKE ALL ON SCHEMA contour_security FROM PUBLIC, contour_manager, contour_accountant, contour_guide, contour_admin, contour_system, contour_auth, contour_login_manager, contour_login_accountant, contour_login_guide, contour_login_admin, contour_login_system, contour_login_auth;
CREATE TABLE IF NOT EXISTS contour_security.sessions (
 token_hash bytea PRIMARY KEY,
 account_id integer NOT NULL REFERENCES public.accounts(account_id) ON DELETE RESTRICT,
 role_code text NOT NULL CHECK (role_code IN ('MANAGER','ACCOUNTANT','GUIDE','ADMIN')),
 issued_at timestamptz NOT NULL,
 expires_at timestamptz NOT NULL CHECK (expires_at>issued_at)
);
ALTER TABLE contour_security.sessions OWNER TO contour_owner;
CREATE INDEX IF NOT EXISTS ct9_sessions_account_idx ON contour_security.sessions(account_id);
REVOKE ALL ON ALL TABLES IN SCHEMA contour_security FROM PUBLIC, contour_manager, contour_accountant, contour_guide, contour_admin, contour_system, contour_auth, contour_login_manager, contour_login_accountant, contour_login_guide, contour_login_admin, contour_login_system, contour_login_auth;
-- Владелец без LOGIN. RLS владельцем не применяется: серверные функции исполняются от его имени.
ALTER TABLE public.roles OWNER TO contour_owner;
ALTER TABLE public.roles ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.roles NO FORCE ROW LEVEL SECURITY;
ALTER TABLE public.employees OWNER TO contour_owner;
ALTER TABLE public.employees ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.employees NO FORCE ROW LEVEL SECURITY;
ALTER TABLE public.accounts OWNER TO contour_owner;
ALTER TABLE public.accounts ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.accounts NO FORCE ROW LEVEL SECURITY;
ALTER TABLE public.clients OWNER TO contour_owner;
ALTER TABLE public.clients ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.clients NO FORCE ROW LEVEL SECURITY;
ALTER TABLE public.applications OWNER TO contour_owner;
ALTER TABLE public.applications ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.applications NO FORCE ROW LEVEL SECURITY;
ALTER TABLE public.tours OWNER TO contour_owner;
ALTER TABLE public.tours ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.tours NO FORCE ROW LEVEL SECURITY;
ALTER TABLE public.tour_cities OWNER TO contour_owner;
ALTER TABLE public.tour_cities ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.tour_cities NO FORCE ROW LEVEL SECURITY;
ALTER TABLE public.hotels OWNER TO contour_owner;
ALTER TABLE public.hotels ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.hotels NO FORCE ROW LEVEL SECURITY;
ALTER TABLE public.transfers OWNER TO contour_owner;
ALTER TABLE public.transfers ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.transfers NO FORCE ROW LEVEL SECURITY;
ALTER TABLE public.excursions OWNER TO contour_owner;
ALTER TABLE public.excursions ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.excursions NO FORCE ROW LEVEL SECURITY;
ALTER TABLE public.tour_guides OWNER TO contour_owner;
ALTER TABLE public.tour_guides ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.tour_guides NO FORCE ROW LEVEL SECURITY;
ALTER TABLE public.bookings OWNER TO contour_owner;
ALTER TABLE public.bookings ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.bookings NO FORCE ROW LEVEL SECURITY;
ALTER TABLE public.tourists OWNER TO contour_owner;
ALTER TABLE public.tourists ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.tourists NO FORCE ROW LEVEL SECURITY;
ALTER TABLE public.payments OWNER TO contour_owner;
ALTER TABLE public.payments ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.payments NO FORCE ROW LEVEL SECURITY;
ALTER TABLE public.audit_logs OWNER TO contour_owner;
ALTER TABLE public.audit_logs ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.audit_logs NO FORCE ROW LEVEL SECURITY;
ALTER TYPE public.tour_category OWNER TO contour_owner;
REVOKE ALL ON TYPE public.tour_category FROM PUBLIC, contour_manager, contour_accountant, contour_guide, contour_admin, contour_system, contour_auth, contour_login_manager, contour_login_accountant, contour_login_guide, contour_login_admin, contour_login_system, contour_login_auth;
GRANT USAGE ON TYPE public.tour_category TO contour_manager, contour_accountant, contour_guide, contour_admin, contour_system, contour_auth;
ALTER TYPE public.tour_status OWNER TO contour_owner;
REVOKE ALL ON TYPE public.tour_status FROM PUBLIC, contour_manager, contour_accountant, contour_guide, contour_admin, contour_system, contour_auth, contour_login_manager, contour_login_accountant, contour_login_guide, contour_login_admin, contour_login_system, contour_login_auth;
GRANT USAGE ON TYPE public.tour_status TO contour_manager, contour_accountant, contour_guide, contour_admin, contour_system, contour_auth;
ALTER TYPE public.booking_status OWNER TO contour_owner;
REVOKE ALL ON TYPE public.booking_status FROM PUBLIC, contour_manager, contour_accountant, contour_guide, contour_admin, contour_system, contour_auth, contour_login_manager, contour_login_accountant, contour_login_guide, contour_login_admin, contour_login_system, contour_login_auth;
GRANT USAGE ON TYPE public.booking_status TO contour_manager, contour_accountant, contour_guide, contour_admin, contour_system, contour_auth;
ALTER TYPE public.payment_mode OWNER TO contour_owner;
REVOKE ALL ON TYPE public.payment_mode FROM PUBLIC, contour_manager, contour_accountant, contour_guide, contour_admin, contour_system, contour_auth, contour_login_manager, contour_login_accountant, contour_login_guide, contour_login_admin, contour_login_system, contour_login_auth;
GRANT USAGE ON TYPE public.payment_mode TO contour_manager, contour_accountant, contour_guide, contour_admin, contour_system, contour_auth;
ALTER TYPE public.payment_type OWNER TO contour_owner;
REVOKE ALL ON TYPE public.payment_type FROM PUBLIC, contour_manager, contour_accountant, contour_guide, contour_admin, contour_system, contour_auth, contour_login_manager, contour_login_accountant, contour_login_guide, contour_login_admin, contour_login_system, contour_login_auth;
GRANT USAGE ON TYPE public.payment_type TO contour_manager, contour_accountant, contour_guide, contour_admin, contour_system, contour_auth;

-- Контекст пользователя теперь подтверждается токеном, а не только произвольным actor_id.
-- Доверенный владелец сохраняет тестовый режим ПР 8; прикладные подключения его не получают.
CREATE OR REPLACE FUNCTION public.contour_require_actor(p_role text DEFAULT NULL) RETURNS integer
LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path=pg_catalog,public,pg_temp AS $$
DECLARE v_id integer; v_role text; v_token text:=nullif(current_setting('contour.session_token',true),''); v_actor text:=nullif(current_setting('contour.actor_id',true),'');
BEGIN
 BEGIN v_id:=v_actor::integer; EXCEPTION WHEN invalid_text_representation OR numeric_value_out_of_range THEN RAISE EXCEPTION 'Нет полномочий для операции' USING ERRCODE='42501'; END;
 SELECT r.code INTO v_role FROM public.accounts a JOIN public.roles r USING(role_id) WHERE a.account_id=v_id AND a.is_active;
 IF v_role IS NULL OR (p_role IS NOT NULL AND v_role<>p_role) THEN RAISE EXCEPTION 'Нет полномочий для операции' USING ERRCODE='42501'; END IF;
 IF NOT pg_has_role(session_user,'contour_owner','MEMBER') THEN
  IF NOT pg_has_role(session_user,'contour_'||lower(v_role),'MEMBER') THEN RAISE EXCEPTION 'Роль подключения не соответствует аккаунту' USING ERRCODE='42501'; END IF;
  IF v_token IS NULL OR NOT EXISTS(SELECT 1 FROM contour_security.sessions s WHERE s.token_hash=sha256(convert_to(v_token,'UTF8')) AND s.account_id=v_id AND s.role_code=v_role AND s.expires_at>clock_timestamp()) THEN
   RAISE EXCEPTION 'Требуется действительная сессия сотрудника' USING ERRCODE='42501';
  END IF;
 END IF;
 RETURN v_id;
END $$;
CREATE OR REPLACE FUNCTION public.contour_require_system() RETURNS void
LANGUAGE plpgsql VOLATILE SET search_path=pg_catalog,public,pg_temp AS $$
BEGIN
 IF nullif(current_setting('contour.actor_id',true),'') IS NOT NULL OR nullif(current_setting('contour.session_token',true),'') IS NOT NULL OR NOT (pg_has_role(session_user,'contour_owner','MEMBER') OR pg_has_role(session_user,'contour_system','MEMBER')) THEN
  RAISE EXCEPTION 'Нет полномочий системной операции' USING ERRCODE='42501';
 END IF;
END $$;
-- Auth-login — отдельный доверенный backend, браузер никогда не получает его пароль или хэши.
CREATE OR REPLACE FUNCTION public.contour_require_auth() RETURNS void
LANGUAGE plpgsql VOLATILE SET search_path=pg_catalog,public,pg_temp AS $$
BEGIN IF NOT (pg_has_role(session_user,'contour_auth','MEMBER') OR pg_has_role(session_user,'contour_owner','MEMBER')) THEN RAISE EXCEPTION 'Нет полномочий службы авторизации' USING ERRCODE='42501'; END IF; END $$;
CREATE OR REPLACE FUNCTION public.get_auth_credentials(p_username text)
RETURNS TABLE(account_id integer,employee_id integer,username varchar,password_hash varchar,is_active boolean,role_code varchar)
LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path=pg_catalog,public,pg_temp AS $$
BEGIN
 PERFORM contour_require_auth();
 RETURN QUERY SELECT a.account_id,a.employee_id,a.username,a.password_hash,a.is_active,r.code FROM accounts a JOIN roles r USING(role_id) WHERE a.username=p_username;
END $$;
-- Вызывать ТОЛЬКО после проверки пароля Werkzeug сервером Python. TTL 8 часов.
-- Сверка актуального хэша закрывает гонку между проверкой пароля и сменой пароля.
CREATE OR REPLACE FUNCTION public.issue_session(p_account_id integer,p_verified_hash text) RETURNS text
LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path=pg_catalog,public,pg_temp AS $$
DECLARE v_role text; v_token text; v_now timestamptz;
BEGIN
 PERFORM contour_require_auth();
 PERFORM contour_write_lock();
 SELECT r.code INTO v_role FROM accounts a JOIN roles r USING(role_id) WHERE a.account_id=p_account_id AND a.is_active AND a.password_hash=p_verified_hash;
 IF v_role IS NULL THEN RAISE EXCEPTION 'Аккаунт недоступен' USING ERRCODE='42501'; END IF;
 v_now:=clock_timestamp();
 DELETE FROM contour_security.sessions WHERE expires_at<=v_now;
 v_token:=replace(gen_random_uuid()::text,'-','')||replace(gen_random_uuid()::text,'-','');
 INSERT INTO contour_security.sessions(token_hash,account_id,role_code,issued_at,expires_at) VALUES(sha256(convert_to(v_token,'UTF8')),p_account_id,v_role,v_now,v_now+interval '8 hours');
 RETURN v_token;
END $$;
CREATE OR REPLACE FUNCTION public.revoke_session(p_token text) RETURNS boolean
LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path=pg_catalog,public,pg_temp AS $$
BEGIN
 PERFORM contour_require_auth();
 PERFORM contour_write_lock();
 DELETE FROM contour_security.sessions WHERE token_hash=sha256(convert_to(p_token,'UTF8'));
 RETURN FOUND;
END $$;
-- Закрытие сессий при изменении пароля, роли или блокировке. Срабатывает ПОСЛЕ аудита.
CREATE OR REPLACE FUNCTION public.trg_ct9_invalidate_sessions() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,public,pg_temp AS $$
BEGIN
 IF NEW.password_hash IS DISTINCT FROM OLD.password_hash OR NEW.role_id IS DISTINCT FROM OLD.role_id OR (OLD.is_active AND NOT NEW.is_active) THEN
  DELETE FROM contour_security.sessions WHERE account_id=OLD.account_id;
 END IF;
 RETURN NEW;
END $$;
CREATE OR REPLACE TRIGGER ct99_invalidate_sessions AFTER UPDATE ON public.accounts FOR EACH ROW EXECUTE FUNCTION public.trg_ct9_invalidate_sessions();
-- Отдельная операция восстановления доступа. Старая сессия не восстанавливается.
CREATE OR REPLACE PROCEDURE public.activate_account(p_account_id integer)
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,public,pg_temp AS $$
BEGIN
 PERFORM contour_write_lock(); PERFORM contour_require_actor('ADMIN');
 UPDATE accounts SET is_active=true WHERE account_id=p_account_id AND NOT is_active;
 IF NOT FOUND THEN RAISE EXCEPTION 'Аккаунт недоступен для активации'; END IF;
END $$;
-- Расширение отчётных функций для администратора, без предоставления финансового DML.
CREATE OR REPLACE FUNCTION public.contour_require_reporting(p_finance boolean DEFAULT false) RETURNS integer
LANGUAGE plpgsql VOLATILE SET search_path=pg_catalog,public,pg_temp AS $$
DECLARE id integer; code_value text;
BEGIN
 id:=contour_require_actor(); SELECT r.code INTO code_value FROM accounts a JOIN roles r USING(role_id) WHERE a.account_id=id;
 IF code_value NOT IN ('MANAGER','ACCOUNTANT','ADMIN') OR (p_finance AND code_value='MANAGER') THEN RAISE EXCEPTION 'Нет полномочий для операции' USING ERRCODE='42501'; END IF;
 RETURN id;
END $$;
CREATE OR REPLACE FUNCTION public.get_tour_program(p_tour_id integer) RETURNS TABLE(day_no integer,event_at timestamptz,event_type text,detail text) LANGUAGE plpgsql VOLATILE SET search_path=pg_catalog,public,pg_temp AS $$
DECLARE id integer; code_value text;
BEGIN
 id:=contour_require_actor(); SELECT r.code INTO code_value FROM accounts a JOIN roles r USING(role_id) WHERE a.account_id=id;
 IF code_value='GUIDE' THEN PERFORM contour_require_guide_tour(p_tour_id);
 ELSIF code_value NOT IN ('MANAGER','ADMIN') THEN RAISE EXCEPTION 'Нет полномочий для операции' USING ERRCODE='42501'; END IF;
 RETURN QUERY WITH events AS (
 SELECT 'Трансфер'::text AS kind,x.departure_at AS ts,x.departure_point||' — '||x.arrival_point AS info,x.transfer_id AS id FROM transfers x WHERE x.tour_id=p_tour_id
 UNION ALL SELECT 'Экскурсия',x.start_at,x.name::text,x.excursion_id FROM excursions x JOIN tour_cities c USING(tour_city_id) WHERE c.tour_id=p_tour_id
 UNION ALL SELECT 'Заселение',h.check_in_date::timestamp AT TIME ZONE 'Europe/Moscow',h.name::text,h.hotel_id FROM hotels h JOIN tour_cities c USING(tour_city_id) WHERE c.tour_id=p_tour_id)
 SELECT (ev.ts AT TIME ZONE 'Europe/Moscow')::date-(t.start_at AT TIME ZONE 'Europe/Moscow')::date+1,ev.ts,ev.kind,ev.info FROM events ev CROSS JOIN tours t WHERE t.tour_id=p_tour_id ORDER BY ev.ts,ev.kind,ev.id;
END $$;
CREATE OR REPLACE FUNCTION public.get_financial_report(p_from timestamptz,p_to timestamptz) RETURNS TABLE(tour_id integer,tour_name varchar,receipts numeric,refunds_paid numeric,net_receipts numeric,refunds_pending numeric) LANGUAGE plpgsql VOLATILE SET search_path=pg_catalog,public,pg_temp AS $$
BEGIN
 PERFORM contour_require_reporting(true); PERFORM contour_check_period(p_from,p_to);
 RETURN QUERY WITH f AS (SELECT b.tour_id,
 coalesce(sum(p.amount) FILTER(WHERE p.operation_type<>'REFUND' AND p.confirmed_at>=p_from AND p.confirmed_at<p_to),0) AS inc,
 coalesce(sum(p.amount) FILTER(WHERE p.operation_type='REFUND' AND p.confirmed_at>=p_from AND p.confirmed_at<p_to),0) AS outflow,
 coalesce(sum(p.amount) FILTER(WHERE p.operation_type='REFUND' AND p.created_at<p_to AND (p.confirmed_at IS NULL OR p.confirmed_at>=p_to)),0) AS pending
 FROM bookings b JOIN payments p ON p.booking_id=b.booking_id GROUP BY b.tour_id)
 SELECT t.tour_id,t.name,coalesce(f.inc,0),coalesce(f.outflow,0),coalesce(f.inc,0)-coalesce(f.outflow,0),coalesce(f.pending,0) FROM tours t LEFT JOIN f ON f.tour_id=t.tour_id ORDER BY 5 DESC,t.tour_id;
END $$;
CREATE OR REPLACE FUNCTION public.get_cancellation_report(p_from timestamptz,p_to timestamptz) RETURNS TABLE(cause text,booking_count bigint,released_seats bigint) LANGUAGE plpgsql VOLATILE SET search_path=pg_catalog,public,pg_temp AS $$
BEGIN
 PERFORM contour_require_reporting(false); PERFORM contour_check_period(p_from,p_to);
 RETURN QUERY SELECT l.new_data->>'status',count(*),sum(b.tourists_count) FROM audit_logs l JOIN bookings b ON b.booking_id=l.entity_id WHERE l.entity_type='Booking' AND l.action_type='UPDATE' AND l.new_data->>'status' IN ('CANCELLED_CLIENT','CANCELLED_NONPAYMENT','CANCELLED_AGENCY') AND l.old_data->>'status' IS DISTINCT FROM l.new_data->>'status' AND l.created_at>=p_from AND l.created_at<p_to GROUP BY 1 ORDER BY 1;
END $$;
CREATE OR REPLACE FUNCTION public.get_conversion_report(p_from timestamptz,p_to timestamptz) RETURNS TABLE(manager_id integer,manager_name text,applications_count bigint,booked_count bigint,conversion_pct numeric) LANGUAGE plpgsql VOLATILE SET search_path=pg_catalog,public,pg_temp AS $$
BEGIN
 PERFORM contour_require_reporting(false); PERFORM contour_check_period(p_from,p_to);
 RETURN QUERY SELECT e.employee_id,concat_ws(' ',e.last_name,e.first_name,e.middle_name),count(a.application_id),count(b.booking_id),round(100.0*count(b.booking_id)/count(a.application_id),2) FROM employees e JOIN applications a ON a.manager_id=e.employee_id LEFT JOIN bookings b ON b.application_id=a.application_id AND b.created_at<p_to WHERE a.created_at>=p_from AND a.created_at<p_to GROUP BY e.employee_id ORDER BY 5 DESC,e.employee_id;
END $$;
CREATE OR REPLACE FUNCTION public.get_occupancy_report(p_from timestamptz,p_to timestamptz) RETURNS TABLE(tour_id integer,tour_name varchar,capacity integer,occupied bigint,free_seats bigint,occupancy_pct numeric) LANGUAGE plpgsql VOLATILE SET search_path=pg_catalog,public,pg_temp AS $$
BEGIN
 PERFORM contour_require_reporting(false); PERFORM contour_check_period(p_from,p_to);
 RETURN QUERY SELECT t.tour_id,t.name,t.capacity,get_occupied_seats(t.tour_id),get_available_seats(t.tour_id),get_tour_occupancy(t.tour_id) FROM tours t WHERE t.start_at>=p_from AND t.start_at<p_to ORDER BY t.start_at,t.tour_id;
END $$;

-- Ограниченные API-выборки. Внутренние вычислительные функции не выдаются напрямую.
CREATE OR REPLACE FUNCTION public.api_tour_catalog()
RETURNS TABLE(tour_id integer,tour_name varchar,country varchar,category tour_category,start_at timestamptz,end_at timestamptz,capacity integer,price_per_person numeric,status tour_status,free_seats bigint)
LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path=pg_catalog,public,pg_temp AS $$
DECLARE id integer; rc text;
BEGIN
 id:=contour_require_actor(); SELECT r.code INTO rc FROM accounts a JOIN roles r USING(role_id) WHERE a.account_id=id;
 IF rc NOT IN ('MANAGER','ADMIN') THEN RAISE EXCEPTION 'Нет полномочий для операции' USING ERRCODE='42501'; END IF;
 RETURN QUERY SELECT t.tour_id,t.name,t.country,t.category,t.start_at,t.end_at,t.capacity,t.price_per_person,t.status,get_available_seats(t.tour_id) FROM tours t ORDER BY t.start_at,t.tour_id;
END $$;
CREATE OR REPLACE FUNCTION public.api_application_status(p_application_id integer) RETURNS text
LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path=pg_catalog,public,pg_temp AS $$
BEGIN PERFORM contour_require_actor('MANAGER'); RETURN get_application_status(p_application_id); END $$;
CREATE OR REPLACE FUNCTION public.api_tour_readiness(p_tour_id integer)
RETURNS TABLE(has_route boolean,has_guide boolean,unpaid_bookings bigint,incomplete_bookings bigint)
LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path=pg_catalog,public,pg_temp AS $$
BEGIN PERFORM contour_require_actor('ADMIN'); RETURN QUERY SELECT * FROM get_tour_readiness(p_tour_id); END $$;
CREATE OR REPLACE FUNCTION public.api_guide_conflict(p_employee integer,p_tour integer,p_start timestamptz,p_end timestamptz) RETURNS boolean
LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path=pg_catalog,public,pg_temp AS $$
BEGIN PERFORM contour_require_actor('ADMIN'); RETURN guide_has_conflict(p_employee,p_tour,p_start,p_end); END $$;
CREATE OR REPLACE FUNCTION public.get_manager_directory()
RETURNS TABLE(employee_id integer,employee_name text)
LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path=pg_catalog,public,pg_temp AS $$
BEGIN
 PERFORM contour_require_actor('MANAGER');
 RETURN QUERY SELECT e.employee_id,concat_ws(' ',e.last_name,e.first_name,e.middle_name) FROM employees e JOIN accounts a USING(employee_id) JOIN roles r USING(role_id) WHERE a.is_active AND r.code='MANAGER' ORDER BY e.employee_id;
END $$;
CREATE OR REPLACE FUNCTION public.get_billing_bookings()
RETURNS TABLE(booking_id integer,client_id integer,client_name text,tour_id integer,tour_name varchar,status booking_status,total numeric,paid numeric,remaining numeric)
LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path=pg_catalog,public,pg_temp AS $$
BEGIN
 PERFORM contour_require_actor('ACCOUNTANT');
 RETURN QUERY SELECT b.booking_id,c.client_id,concat_ws(' ',c.last_name,c.first_name,c.middle_name),t.tour_id,t.name,b.status,get_booking_total(b.booking_id),get_paid_amount(b.booking_id),get_remaining_amount(b.booking_id) FROM bookings b JOIN applications a USING(application_id) JOIN clients c USING(client_id) JOIN tours t USING(tour_id) ORDER BY b.booking_id;
END $$;
CREATE OR REPLACE FUNCTION public.get_booking_payments(p_booking_id integer)
RETURNS TABLE(payment_id integer,operation_type payment_type,amount numeric,created_at timestamptz,confirmed_at timestamptz)
LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path=pg_catalog,public,pg_temp AS $$
BEGIN
 PERFORM contour_require_actor('ACCOUNTANT');
 RETURN QUERY SELECT p.payment_id,p.operation_type,p.amount,p.created_at,p.confirmed_at FROM payments p WHERE p.booking_id=p_booking_id ORDER BY p.created_at,p.payment_id;
END $$;

-- Все серверные объекты в публичной схеме принадлежат техническому владельцу.
-- Повышенные полномочия только у разрешённых точек входа и триггеров.
DO $routines$ DECLARE r record; kind text; sig text; BEGIN
 FOR r IN SELECT p.oid,p.proname,p.prokind,p.prorettype,pg_get_function_identity_arguments(p.oid) AS args FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname='public' AND p.prokind IN ('f','p') LOOP
  kind:=CASE WHEN r.prokind='p' THEN 'PROCEDURE' ELSE 'FUNCTION' END;
  sig:=format('public.%I(%s)',r.proname,r.args);
  EXECUTE format('ALTER %s %s OWNER TO contour_owner',kind,sig);
  EXECUTE format('ALTER %s %s SET search_path TO pg_catalog, public, pg_temp',kind,sig);
  IF r.prorettype='trigger'::regtype OR r.proname=ANY(ARRAY['activate_account', 'api_application_status', 'api_guide_conflict', 'api_tour_catalog', 'api_tour_readiness', 'assign_guide', 'block_account', 'cancel_booking', 'cancel_tour', 'cancel_unstarted_tour', 'change_account_role', 'close_application', 'complete_tour', 'confirm_refund', 'contour_require_actor', 'create_booking', 'find_matching_tours', 'get_audit_log', 'get_auth_credentials', 'get_billing_bookings', 'get_booking_finance', 'get_booking_history', 'get_booking_payments', 'get_cancellation_report', 'get_conversion_report', 'get_financial_report', 'get_guide_tourists', 'get_guide_tours', 'get_manager_directory', 'get_new_applications', 'get_occupancy_report', 'get_overdue_for_staff', 'get_pending_refunds', 'get_staff_accounts', 'get_tour_program', 'issue_session', 'log_auth_event', 'open_tour', 'process_expired_bookings', 'process_tour_lifecycle', 'register_payment', 'revoke_session', 'start_tour', 'unassign_guide']) THEN EXECUTE format('ALTER %s %s SECURITY DEFINER',kind,sig);
  ELSE EXECUTE format('ALTER %s %s SECURITY INVOKER',kind,sig); END IF;
 END LOOP;
END $routines$;
-- PUBLIC по умолчанию имеет EXECUTE; снимаем все старые права, затем только белый список.
REVOKE ALL PRIVILEGES ON ALL ROUTINES IN SCHEMA public FROM PUBLIC, contour_manager, contour_accountant, contour_guide, contour_admin, contour_system, contour_auth, contour_login_manager, contour_login_accountant, contour_login_guide, contour_login_admin, contour_login_system, contour_login_auth;
REVOKE ALL PRIVILEGES ON ALL TABLES IN SCHEMA public FROM PUBLIC, contour_manager, contour_accountant, contour_guide, contour_admin, contour_system, contour_auth, contour_login_manager, contour_login_accountant, contour_login_guide, contour_login_admin, contour_login_system, contour_login_auth;
REVOKE ALL PRIVILEGES ON ALL SEQUENCES IN SCHEMA public FROM PUBLIC, contour_manager, contour_accountant, contour_guide, contour_admin, contour_system, contour_auth, contour_login_manager, contour_login_accountant, contour_login_guide, contour_login_admin, contour_login_system, contour_login_auth;
-- REVOKE табличного права не снимает отдельные column grants. Чистим их тоже.
DO $cols$ DECLARE r record; BEGIN
 FOR r IN SELECT c.relname,string_agg(format('%I',a.attname),',' ORDER BY a.attnum) AS cols FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace JOIN pg_attribute a ON a.attrelid=c.oid WHERE n.nspname='public' AND c.relkind='r' AND a.attnum>0 AND NOT a.attisdropped GROUP BY c.relname LOOP
  EXECUTE format('REVOKE ALL PRIVILEGES (%s) ON TABLE public.%I FROM PUBLIC, contour_manager, contour_accountant, contour_guide, contour_admin, contour_system, contour_auth, contour_login_manager, contour_login_accountant, contour_login_guide, contour_login_admin, contour_login_system, contour_login_auth',r.cols,r.relname);
 END LOOP;
END $cols$;
ALTER DEFAULT PRIVILEGES FOR ROLE contour_owner REVOKE EXECUTE ON ROUTINES FROM PUBLIC;
DO $defaults$ BEGIN EXECUTE format('ALTER DEFAULT PRIVILEGES FOR ROLE %I REVOKE EXECUTE ON ROUTINES FROM PUBLIC',session_user); END $defaults$;

-- Политики RLS для прямого DML/SELECT: проверка активной сессии и прикладной роли.
DO $$ BEGIN IF EXISTS(SELECT 1 FROM pg_policies WHERE schemaname='public' AND policyname NOT IN ('ct9_manager','ct9_admin')) THEN RAISE EXCEPTION 'Обнаружена посторонняя политика RLS'; END IF; END $$;
DROP POLICY IF EXISTS ct9_manager ON public.roles;
DROP POLICY IF EXISTS ct9_manager ON public.employees;
DROP POLICY IF EXISTS ct9_manager ON public.accounts;
DROP POLICY IF EXISTS ct9_manager ON public.clients;
DROP POLICY IF EXISTS ct9_manager ON public.applications;
DROP POLICY IF EXISTS ct9_manager ON public.tours;
DROP POLICY IF EXISTS ct9_manager ON public.tour_cities;
DROP POLICY IF EXISTS ct9_manager ON public.hotels;
DROP POLICY IF EXISTS ct9_manager ON public.transfers;
DROP POLICY IF EXISTS ct9_manager ON public.excursions;
DROP POLICY IF EXISTS ct9_manager ON public.tour_guides;
DROP POLICY IF EXISTS ct9_manager ON public.bookings;
DROP POLICY IF EXISTS ct9_manager ON public.tourists;
DROP POLICY IF EXISTS ct9_manager ON public.payments;
DROP POLICY IF EXISTS ct9_manager ON public.audit_logs;
DROP POLICY IF EXISTS ct9_admin ON public.roles;
DROP POLICY IF EXISTS ct9_admin ON public.employees;
DROP POLICY IF EXISTS ct9_admin ON public.accounts;
DROP POLICY IF EXISTS ct9_admin ON public.clients;
DROP POLICY IF EXISTS ct9_admin ON public.applications;
DROP POLICY IF EXISTS ct9_admin ON public.tours;
DROP POLICY IF EXISTS ct9_admin ON public.tour_cities;
DROP POLICY IF EXISTS ct9_admin ON public.hotels;
DROP POLICY IF EXISTS ct9_admin ON public.transfers;
DROP POLICY IF EXISTS ct9_admin ON public.excursions;
DROP POLICY IF EXISTS ct9_admin ON public.tour_guides;
DROP POLICY IF EXISTS ct9_admin ON public.bookings;
DROP POLICY IF EXISTS ct9_admin ON public.tourists;
DROP POLICY IF EXISTS ct9_admin ON public.payments;
DROP POLICY IF EXISTS ct9_admin ON public.audit_logs;
CREATE POLICY ct9_manager ON public.clients TO contour_manager USING (public.contour_require_actor('MANAGER') IS NOT NULL) WITH CHECK (public.contour_require_actor('MANAGER') IS NOT NULL);
GRANT SELECT ON TABLE public.clients TO contour_manager;
GRANT INSERT (last_name,first_name,middle_name,phone,email) ON TABLE public.clients TO contour_manager;
GRANT UPDATE (last_name,first_name,middle_name,phone,email) ON TABLE public.clients TO contour_manager;
CREATE POLICY ct9_manager ON public.applications TO contour_manager USING (public.contour_require_actor('MANAGER') IS NOT NULL) WITH CHECK (public.contour_require_actor('MANAGER') IS NOT NULL);
GRANT SELECT ON TABLE public.applications TO contour_manager;
GRANT INSERT (client_id,manager_id,preferred_country,preferred_category,desired_start_date,desired_end_date,tourists_count,max_budget) ON TABLE public.applications TO contour_manager;
GRANT UPDATE (manager_id,preferred_country,preferred_category,desired_start_date,desired_end_date,tourists_count,max_budget) ON TABLE public.applications TO contour_manager;
CREATE POLICY ct9_manager ON public.bookings TO contour_manager USING (public.contour_require_actor('MANAGER') IS NOT NULL) WITH CHECK (public.contour_require_actor('MANAGER') IS NOT NULL);
GRANT SELECT ON TABLE public.bookings TO contour_manager;
CREATE POLICY ct9_manager ON public.tourists TO contour_manager USING (public.contour_require_actor('MANAGER') IS NOT NULL) WITH CHECK (public.contour_require_actor('MANAGER') IS NOT NULL);
GRANT SELECT ON TABLE public.tourists TO contour_manager;
GRANT INSERT (booking_id,last_name,first_name,middle_name,birth_date,passport_country,passport_series,passport_number,passport_issue_date,passport_expiry_date) ON TABLE public.tourists TO contour_manager;
GRANT UPDATE (last_name,first_name,middle_name,birth_date,passport_country,passport_series,passport_number,passport_issue_date,passport_expiry_date) ON TABLE public.tourists TO contour_manager;
GRANT DELETE ON TABLE public.tourists TO contour_manager;
CREATE POLICY ct9_manager ON public.tours TO contour_manager USING (public.contour_require_actor('MANAGER') IS NOT NULL) WITH CHECK (public.contour_require_actor('MANAGER') IS NOT NULL);
GRANT SELECT ON TABLE public.tours TO contour_manager;
CREATE POLICY ct9_manager ON public.tour_cities TO contour_manager USING (public.contour_require_actor('MANAGER') IS NOT NULL) WITH CHECK (public.contour_require_actor('MANAGER') IS NOT NULL);
GRANT SELECT ON TABLE public.tour_cities TO contour_manager;
CREATE POLICY ct9_manager ON public.hotels TO contour_manager USING (public.contour_require_actor('MANAGER') IS NOT NULL) WITH CHECK (public.contour_require_actor('MANAGER') IS NOT NULL);
GRANT SELECT ON TABLE public.hotels TO contour_manager;
CREATE POLICY ct9_manager ON public.transfers TO contour_manager USING (public.contour_require_actor('MANAGER') IS NOT NULL) WITH CHECK (public.contour_require_actor('MANAGER') IS NOT NULL);
GRANT SELECT ON TABLE public.transfers TO contour_manager;
CREATE POLICY ct9_manager ON public.excursions TO contour_manager USING (public.contour_require_actor('MANAGER') IS NOT NULL) WITH CHECK (public.contour_require_actor('MANAGER') IS NOT NULL);
GRANT SELECT ON TABLE public.excursions TO contour_manager;
CREATE POLICY ct9_admin ON public.tours TO contour_admin USING (public.contour_require_actor('ADMIN') IS NOT NULL) WITH CHECK (public.contour_require_actor('ADMIN') IS NOT NULL);
GRANT SELECT ON TABLE public.tours TO contour_admin;
GRANT INSERT (name,country,category,start_at,end_at,capacity,price_per_person,description) ON TABLE public.tours TO contour_admin;
GRANT UPDATE (name,country,category,start_at,end_at,capacity,price_per_person,description) ON TABLE public.tours TO contour_admin;
GRANT DELETE ON TABLE public.tours TO contour_admin;
CREATE POLICY ct9_admin ON public.tour_cities TO contour_admin USING (public.contour_require_actor('ADMIN') IS NOT NULL) WITH CHECK (public.contour_require_actor('ADMIN') IS NOT NULL);
GRANT SELECT ON TABLE public.tour_cities TO contour_admin;
GRANT INSERT (tour_id,city_name,visit_order) ON TABLE public.tour_cities TO contour_admin;
GRANT UPDATE (city_name,visit_order) ON TABLE public.tour_cities TO contour_admin;
GRANT DELETE ON TABLE public.tour_cities TO contour_admin;
CREATE POLICY ct9_admin ON public.hotels TO contour_admin USING (public.contour_require_actor('ADMIN') IS NOT NULL) WITH CHECK (public.contour_require_actor('ADMIN') IS NOT NULL);
GRANT SELECT ON TABLE public.hotels TO contour_admin;
GRANT INSERT (tour_city_id,name,address,check_in_date,check_out_date,description) ON TABLE public.hotels TO contour_admin;
GRANT UPDATE (name,address,check_in_date,check_out_date,description) ON TABLE public.hotels TO contour_admin;
GRANT DELETE ON TABLE public.hotels TO contour_admin;
CREATE POLICY ct9_admin ON public.transfers TO contour_admin USING (public.contour_require_actor('ADMIN') IS NOT NULL) WITH CHECK (public.contour_require_actor('ADMIN') IS NOT NULL);
GRANT SELECT ON TABLE public.transfers TO contour_admin;
GRANT INSERT (tour_id,transport_type,departure_point,arrival_point,departure_at,arrival_at,description) ON TABLE public.transfers TO contour_admin;
GRANT UPDATE (transport_type,departure_point,arrival_point,departure_at,arrival_at,description) ON TABLE public.transfers TO contour_admin;
GRANT DELETE ON TABLE public.transfers TO contour_admin;
CREATE POLICY ct9_admin ON public.excursions TO contour_admin USING (public.contour_require_actor('ADMIN') IS NOT NULL) WITH CHECK (public.contour_require_actor('ADMIN') IS NOT NULL);
GRANT SELECT ON TABLE public.excursions TO contour_admin;
GRANT INSERT (tour_city_id,name,start_at,end_at,meeting_point,description) ON TABLE public.excursions TO contour_admin;
GRANT UPDATE (name,start_at,end_at,meeting_point,description) ON TABLE public.excursions TO contour_admin;
GRANT DELETE ON TABLE public.excursions TO contour_admin;
CREATE POLICY ct9_admin ON public.tour_guides TO contour_admin USING (public.contour_require_actor('ADMIN') IS NOT NULL) WITH CHECK (public.contour_require_actor('ADMIN') IS NOT NULL);
GRANT SELECT ON TABLE public.tour_guides TO contour_admin;
CREATE POLICY ct9_admin ON public.employees TO contour_admin USING (public.contour_require_actor('ADMIN') IS NOT NULL) WITH CHECK (public.contour_require_actor('ADMIN') IS NOT NULL);
GRANT SELECT ON TABLE public.employees TO contour_admin;
GRANT INSERT (last_name,first_name,middle_name,phone,email) ON TABLE public.employees TO contour_admin;
GRANT UPDATE (last_name,first_name,middle_name,phone,email) ON TABLE public.employees TO contour_admin;
CREATE POLICY ct9_admin ON public.roles TO contour_admin USING (public.contour_require_actor('ADMIN') IS NOT NULL) WITH CHECK (public.contour_require_actor('ADMIN') IS NOT NULL);
GRANT SELECT ON TABLE public.roles TO contour_admin;
CREATE POLICY ct9_admin ON public.accounts TO contour_admin USING (public.contour_require_actor('ADMIN') IS NOT NULL) WITH CHECK (public.contour_require_actor('ADMIN') IS NOT NULL);
GRANT SELECT (account_id,employee_id,role_id,username,is_active,created_at) ON TABLE public.accounts TO contour_admin;
GRANT INSERT (employee_id,role_id,username,password_hash) ON TABLE public.accounts TO contour_admin;
GRANT UPDATE (username,password_hash) ON TABLE public.accounts TO contour_admin;

-- Точный список имён, по одной сигнатуре на имя; если объект отсутствует/перегружен, откат.
DO $grant$ DECLARE v text; r record; BEGIN
 FOREACH v IN ARRAY ARRAY['create_booking', 'close_application', 'cancel_booking', 'find_matching_tours', 'get_new_applications', 'get_booking_history', 'get_booking_finance', 'get_overdue_for_staff', 'get_tour_program', 'get_cancellation_report', 'get_conversion_report', 'get_occupancy_report', 'api_tour_catalog', 'api_application_status', 'get_manager_directory', 'log_auth_event', 'contour_require_actor'] LOOP
  IF (SELECT count(*) FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname='public' AND p.proname=v AND p.prokind IN ('f','p'))<>1 THEN RAISE EXCEPTION 'Нет уникальной сигнатуры: %',v; END IF;
  SELECT p.prokind,pg_get_function_identity_arguments(p.oid) AS args INTO r FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname='public' AND p.proname=v;
  EXECUTE format('GRANT EXECUTE ON %s public.%I(%s) TO contour_manager',CASE WHEN r.prokind='p' THEN 'PROCEDURE' ELSE 'FUNCTION' END,v,r.args);
 END LOOP;
END $grant$;
DO $grant$ DECLARE v text; r record; BEGIN
 FOREACH v IN ARRAY ARRAY['register_payment', 'confirm_refund', 'get_booking_history', 'get_booking_finance', 'get_pending_refunds', 'get_financial_report', 'get_cancellation_report', 'get_occupancy_report', 'get_overdue_for_staff', 'get_billing_bookings', 'get_booking_payments', 'log_auth_event', 'contour_require_actor'] LOOP
  IF (SELECT count(*) FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname='public' AND p.proname=v AND p.prokind IN ('f','p'))<>1 THEN RAISE EXCEPTION 'Нет уникальной сигнатуры: %',v; END IF;
  SELECT p.prokind,pg_get_function_identity_arguments(p.oid) AS args INTO r FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname='public' AND p.proname=v;
  EXECUTE format('GRANT EXECUTE ON %s public.%I(%s) TO contour_accountant',CASE WHEN r.prokind='p' THEN 'PROCEDURE' ELSE 'FUNCTION' END,v,r.args);
 END LOOP;
END $grant$;
DO $grant$ DECLARE v text; r record; BEGIN
 FOREACH v IN ARRAY ARRAY['get_guide_tours', 'get_guide_tourists', 'get_tour_program', 'log_auth_event', 'contour_require_actor'] LOOP
  IF (SELECT count(*) FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname='public' AND p.proname=v AND p.prokind IN ('f','p'))<>1 THEN RAISE EXCEPTION 'Нет уникальной сигнатуры: %',v; END IF;
  SELECT p.prokind,pg_get_function_identity_arguments(p.oid) AS args INTO r FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname='public' AND p.proname=v;
  EXECUTE format('GRANT EXECUTE ON %s public.%I(%s) TO contour_guide',CASE WHEN r.prokind='p' THEN 'PROCEDURE' ELSE 'FUNCTION' END,v,r.args);
 END LOOP;
END $grant$;
DO $grant$ DECLARE v text; r record; BEGIN
 FOREACH v IN ARRAY ARRAY['open_tour', 'cancel_tour', 'cancel_unstarted_tour', 'assign_guide', 'unassign_guide', 'block_account', 'activate_account', 'change_account_role', 'get_staff_accounts', 'get_audit_log', 'get_tour_program', 'get_financial_report', 'get_cancellation_report', 'get_conversion_report', 'get_occupancy_report', 'api_tour_catalog', 'api_tour_readiness', 'api_guide_conflict', 'log_auth_event', 'contour_require_actor'] LOOP
  IF (SELECT count(*) FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname='public' AND p.proname=v AND p.prokind IN ('f','p'))<>1 THEN RAISE EXCEPTION 'Нет уникальной сигнатуры: %',v; END IF;
  SELECT p.prokind,pg_get_function_identity_arguments(p.oid) AS args INTO r FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname='public' AND p.proname=v;
  EXECUTE format('GRANT EXECUTE ON %s public.%I(%s) TO contour_admin',CASE WHEN r.prokind='p' THEN 'PROCEDURE' ELSE 'FUNCTION' END,v,r.args);
 END LOOP;
END $grant$;
DO $grant$ DECLARE v text; r record; BEGIN
 FOREACH v IN ARRAY ARRAY['process_expired_bookings', 'process_tour_lifecycle', 'start_tour', 'complete_tour'] LOOP
  IF (SELECT count(*) FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname='public' AND p.proname=v AND p.prokind IN ('f','p'))<>1 THEN RAISE EXCEPTION 'Нет уникальной сигнатуры: %',v; END IF;
  SELECT p.prokind,pg_get_function_identity_arguments(p.oid) AS args INTO r FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname='public' AND p.proname=v;
  EXECUTE format('GRANT EXECUTE ON %s public.%I(%s) TO contour_system',CASE WHEN r.prokind='p' THEN 'PROCEDURE' ELSE 'FUNCTION' END,v,r.args);
 END LOOP;
END $grant$;
DO $grant$ DECLARE v text; r record; BEGIN
 FOREACH v IN ARRAY ARRAY['get_auth_credentials', 'issue_session', 'revoke_session'] LOOP
  IF (SELECT count(*) FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname='public' AND p.proname=v AND p.prokind IN ('f','p'))<>1 THEN RAISE EXCEPTION 'Нет уникальной сигнатуры: %',v; END IF;
  SELECT p.prokind,pg_get_function_identity_arguments(p.oid) AS args INTO r FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname='public' AND p.proname=v;
  EXECUTE format('GRANT EXECUTE ON %s public.%I(%s) TO contour_auth',CASE WHEN r.prokind='p' THEN 'PROCEDURE' ELSE 'FUNCTION' END,v,r.args);
 END LOOP;
END $grant$;
-- Пример явного запрета прямого финансового DML и общего журнала.
REVOKE INSERT,UPDATE,DELETE,TRUNCATE ON public.payments FROM contour_accountant;
REVOKE INSERT,UPDATE,DELETE,TRUNCATE ON public.audit_logs FROM contour_admin;
COMMIT;
