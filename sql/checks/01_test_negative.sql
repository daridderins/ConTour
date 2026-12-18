-- ConTour | Отрицательные тесты
-- PASS означает: PostgreSQL отклонил именно ожидаемое нарушение
BEGIN;
SET LOCAL search_path = public;
-- Данные и временные объекты будут отменены командой ROLLBACK
-- Вымышленные данные, отрицательные ID не расходуют IDENTITY

INSERT INTO clients (client_id,last_name,first_name,phone) VALUES (-6001,'Тестов','Клиент','TEST-0001');
INSERT INTO employees (employee_id,last_name,first_name) VALUES (-6001,'Тестов','Менеджер'),(-6002,'Тестов','Гид'),(-6003,'Тестов','Бухгалтер');
INSERT INTO roles (role_id,code,name) VALUES (-6001,'MANAGER','Менеджер'),(-6002,'GUIDE','Гид'),(-6003,'ACCOUNTANT','Бухгалтер'),(-6004,'ADMIN','Администратор');
INSERT INTO accounts (account_id,employee_id,role_id,username,password_hash) VALUES (-6001,-6001,-6001,'test_manager','TEST_ONLY_NOT_A_REAL_HASH'),(-6002,-6002,-6002,'test_guide','TEST_ONLY_NOT_A_REAL_HASH');
INSERT INTO tours (tour_id,name,country,category,start_at,end_at,capacity,price_per_person,status) VALUES (-6001,'Тестовый тур','Россия','EXCURSION','2027-06-15 09:00+03','2027-06-20 18:00+03',20,50000,'OPEN');
INSERT INTO tour_cities (tour_city_id,tour_id,city_name,visit_order) VALUES (-6001,-6001,'Казань',1);
INSERT INTO hotels (hotel_id,tour_city_id,name,address,check_in_date,check_out_date) VALUES (-6001,-6001,'Тестовый отель','Тестовый адрес','2027-06-15','2027-06-20');
INSERT INTO transfers (transfer_id,tour_id,transport_type,departure_point,arrival_point,departure_at,arrival_at) VALUES (-6001,-6001,'Автобус','Вокзал','Отель','2027-06-15 09:00+03','2027-06-15 10:00+03');
INSERT INTO excursions (excursion_id,tour_city_id,name,start_at,end_at) VALUES (-6001,-6001,'Обзорная экскурсия','2027-06-16 10:00+03','2027-06-16 12:00+03');
INSERT INTO tour_guides (tour_id,employee_id) VALUES (-6001,-6002);
INSERT INTO applications (application_id,client_id,manager_id,preferred_country,desired_start_date,desired_end_date,tourists_count,max_budget,created_at) VALUES (-6001,-6001,-6001,'Россия','2027-06-15','2027-06-20',2,120000,'2027-05-01 09:00+03');
INSERT INTO bookings (booking_id,application_id,tour_id,tourists_count,agreed_unit_price,payment_mode,first_payment_deadline,final_payment_deadline,status,created_at) VALUES (-6001,-6001,-6001,2,50000,'STANDARD','2027-05-03 10:00+03','2027-06-01 09:00+03','WAITING_BALANCE','2027-05-01 10:00+03');
INSERT INTO tourists (tourist_id,booking_id,last_name,first_name,birth_date,passport_country,passport_number,passport_issue_date,passport_expiry_date) VALUES (-6001,-6001,'Тестов','Первый','1990-01-01','Россия','TEST-0001','2020-01-01','2030-01-01'),(-6002,-6001,'Тестова','Вторая','1992-01-01','Россия','TEST-0002','2020-01-01','2030-01-01');
INSERT INTO payments (payment_id,booking_id,operation_type,amount,created_at,confirmed_at) VALUES (-6001,-6001,'PREPAYMENT',50000,'2027-05-01 11:00+03','2027-05-01 11:00+03');
INSERT INTO audit_logs (audit_id,actor_account_id,actor_role,action_type,entity_type,entity_id,new_data) VALUES (-6001,-6001,'MANAGER','INSERT','Booking',-6001,'{"status":"WAITING_PREPAYMENT"}'),(-6002,NULL,NULL,'UPDATE','Booking',-6001,'{"status":"WAITING_BALANCE"}');

CREATE TEMP TABLE test_results (
    test_no integer GENERATED ALWAYS AS IDENTITY,
    category text, test_name text, expected_state text,
    expected_object text, actual_state text, actual_object text,
    result text, diagnostic text
) ON COMMIT DROP;

CREATE FUNCTION pg_temp.expect_error(p_category text, p_name text,
    p_state text, p_object text, p_sql text)
RETURNS void LANGUAGE plpgsql AS $$
DECLARE v_state text; v_constraint text; v_column text; v_message text; v_object text;
BEGIN
    BEGIN
        EXECUTE p_sql;
        -- Даже неожиданно успешная команда должна быть отменена
        RAISE EXCEPTION USING ERRCODE='P0002', MESSAGE='Операция ошибочно разрешена';
    EXCEPTION WHEN OTHERS THEN
        GET STACKED DIAGNOSTICS v_state=RETURNED_SQLSTATE,
            v_constraint=CONSTRAINT_NAME, v_column=COLUMN_NAME, v_message=MESSAGE_TEXT;
    END;
    v_object := CASE WHEN p_state='23502' THEN v_column ELSE v_constraint END;
    INSERT INTO test_results(category,test_name,expected_state,expected_object,
        actual_state,actual_object,result,diagnostic)
    VALUES (p_category,p_name,p_state,p_object,v_state,v_object,
        CASE WHEN v_state=p_state AND (p_object IS NULL OR v_object=p_object)
             THEN 'PASS' ELSE 'FAIL' END,v_message);
END;
$$;

DO $$
BEGIN
    PERFORM pg_temp.expect_error('CHECK', 'ck_clients_names', '23514', 'ck_clients_names', $sql$UPDATE clients SET first_name=' ' WHERE client_id=-6001$sql$);
    PERFORM pg_temp.expect_error('CHECK', 'ck_clients_phone', '23514', 'ck_clients_phone', $sql$UPDATE clients SET phone=' ' WHERE client_id=-6001$sql$);
    PERFORM pg_temp.expect_error('CHECK', 'ck_employees_names', '23514', 'ck_employees_names', $sql$UPDATE employees SET last_name=' ' WHERE employee_id=-6001$sql$);
    PERFORM pg_temp.expect_error('CHECK', 'ck_roles_code', '23514', 'ck_roles_code', $sql$UPDATE roles SET code='INVALID' WHERE role_id=-6001$sql$);
    PERFORM pg_temp.expect_error('CHECK', 'ck_accounts_credentials', '23514', 'ck_accounts_credentials', $sql$UPDATE accounts SET password_hash=' ' WHERE account_id=-6001$sql$);
    PERFORM pg_temp.expect_error('CHECK', 'ck_tours_dates', '23514', 'ck_tours_dates', $sql$UPDATE tours SET end_at=start_at WHERE tour_id=-6001$sql$);
    PERFORM pg_temp.expect_error('CHECK', 'ck_tours_capacity', '23514', 'ck_tours_capacity', $sql$UPDATE tours SET capacity=0 WHERE tour_id=-6001$sql$);
    PERFORM pg_temp.expect_error('CHECK', 'ck_tours_price', '23514', 'ck_tours_price', $sql$UPDATE tours SET price_per_person=-1 WHERE tour_id=-6001$sql$);
    PERFORM pg_temp.expect_error('CHECK', 'ck_tour_cities_order', '23514', 'ck_tour_cities_order', $sql$UPDATE tour_cities SET visit_order=0 WHERE tour_city_id=-6001$sql$);
    PERFORM pg_temp.expect_error('CHECK', 'ck_hotels_dates', '23514', 'ck_hotels_dates', $sql$UPDATE hotels SET check_out_date=check_in_date WHERE hotel_id=-6001$sql$);
    PERFORM pg_temp.expect_error('CHECK', 'ck_transfers_dates', '23514', 'ck_transfers_dates', $sql$UPDATE transfers SET arrival_at=departure_at WHERE transfer_id=-6001$sql$);
    PERFORM pg_temp.expect_error('CHECK', 'ck_excursions_dates', '23514', 'ck_excursions_dates', $sql$UPDATE excursions SET end_at=start_at WHERE excursion_id=-6001$sql$);
    PERFORM pg_temp.expect_error('CHECK', 'ck_applications_preference', '23514', 'ck_applications_preference', $sql$UPDATE applications SET preferred_country=NULL, preferred_category=NULL WHERE application_id=-6001$sql$);
    PERFORM pg_temp.expect_error('CHECK', 'ck_applications_dates', '23514', 'ck_applications_dates', $sql$UPDATE applications SET desired_end_date=desired_start_date-1 WHERE application_id=-6001$sql$);
    PERFORM pg_temp.expect_error('CHECK', 'ck_applications_count', '23514', 'ck_applications_count', $sql$UPDATE applications SET tourists_count=0 WHERE application_id=-6001$sql$);
    PERFORM pg_temp.expect_error('CHECK', 'ck_applications_budget', '23514', 'ck_applications_budget', $sql$UPDATE applications SET max_budget=0 WHERE application_id=-6001$sql$);
    PERFORM pg_temp.expect_error('CHECK', 'ck_applications_closed', '23514', 'ck_applications_closed', $sql$UPDATE applications SET closed_at=created_at-interval '1 second' WHERE application_id=-6001$sql$);
    PERFORM pg_temp.expect_error('CHECK', 'ck_bookings_count', '23514', 'ck_bookings_count', $sql$UPDATE bookings SET tourists_count=0 WHERE booking_id=-6001$sql$);
    PERFORM pg_temp.expect_error('CHECK', 'ck_bookings_price', '23514', 'ck_bookings_price', $sql$UPDATE bookings SET agreed_unit_price=0 WHERE booking_id=-6001$sql$);
    PERFORM pg_temp.expect_error('CHECK', 'ck_bookings_deadlines', '23514', 'ck_bookings_deadlines', $sql$UPDATE bookings SET first_payment_deadline=created_at WHERE booking_id=-6001$sql$);
    PERFORM pg_temp.expect_error('CHECK', 'ck_bookings_full_deadline', '23514', 'ck_bookings_full_deadline', $sql$UPDATE bookings SET payment_mode='FULL',status='WAITING_FULL_PAYMENT' WHERE booking_id=-6001$sql$);
    PERFORM pg_temp.expect_error('CHECK', 'ck_bookings_mode_status', '23514', 'ck_bookings_mode_status', $sql$UPDATE bookings SET status='WAITING_FULL_PAYMENT' WHERE booking_id=-6001$sql$);
    PERFORM pg_temp.expect_error('CHECK', 'ck_tourists_names', '23514', 'ck_tourists_names', $sql$UPDATE tourists SET first_name=' ' WHERE tourist_id=-6001$sql$);
    PERFORM pg_temp.expect_error('CHECK', 'ck_tourists_passport', '23514', 'ck_tourists_passport', $sql$UPDATE tourists SET passport_number=' ' WHERE tourist_id=-6001$sql$);
    PERFORM pg_temp.expect_error('CHECK', 'ck_tourists_dates', '23514', 'ck_tourists_dates', $sql$UPDATE tourists SET passport_issue_date=birth_date-1 WHERE tourist_id=-6001$sql$);
    PERFORM pg_temp.expect_error('CHECK', 'ck_payments_amount', '23514', 'ck_payments_amount', $sql$UPDATE payments SET amount=0 WHERE payment_id=-6001$sql$);
    PERFORM pg_temp.expect_error('CHECK', 'ck_payments_confirmation', '23514', 'ck_payments_confirmation', $sql$UPDATE payments SET confirmed_at=NULL WHERE payment_id=-6001$sql$);
    PERFORM pg_temp.expect_error('CHECK', 'ck_payments_dates', '23514', 'ck_payments_dates', $sql$UPDATE payments SET confirmed_at=created_at-interval '1 second' WHERE payment_id=-6001$sql$);
    PERFORM pg_temp.expect_error('CHECK', 'ck_audit_logs_actor', '23514', 'ck_audit_logs_actor', $sql$UPDATE audit_logs SET actor_role=NULL WHERE audit_id=-6001$sql$);
    PERFORM pg_temp.expect_error('CHECK', 'ck_audit_logs_action', '23514', 'ck_audit_logs_action', $sql$UPDATE audit_logs SET action_type='INVALID' WHERE audit_id=-6001$sql$);
    PERFORM pg_temp.expect_error('CHECK', 'ck_audit_logs_snapshots', '23514', 'ck_audit_logs_snapshots', $sql$UPDATE audit_logs SET new_data='[]'::jsonb WHERE audit_id=-6001$sql$);
    PERFORM pg_temp.expect_error('UNIQUE', 'uq_roles_code', '23505', 'uq_roles_code', $sql$INSERT INTO roles (role_id,code,name) VALUES (-6099,'MANAGER','Другая роль')$sql$);
    PERFORM pg_temp.expect_error('UNIQUE', 'uq_roles_name', '23505', 'uq_roles_name', $sql$UPDATE roles SET name='Менеджер' WHERE role_id=-6002$sql$);
    PERFORM pg_temp.expect_error('UNIQUE', 'uq_accounts_employee', '23505', 'uq_accounts_employee', $sql$INSERT INTO accounts (account_id,employee_id,role_id,username,password_hash) VALUES (-6099,-6001,-6001,'test_other','test')$sql$);
    PERFORM pg_temp.expect_error('UNIQUE', 'uq_accounts_username', '23505', 'uq_accounts_username', $sql$UPDATE accounts SET username='test_manager' WHERE account_id=-6002$sql$);
    PERFORM pg_temp.expect_error('UNIQUE', 'uq_tour_cities_order', '23505', 'uq_tour_cities_order', $sql$INSERT INTO tour_cities (tour_city_id,tour_id,city_name,visit_order) VALUES (-6099,-6001,'Другой город',1)$sql$);
    PERFORM pg_temp.expect_error('UNIQUE', 'uq_bookings_application', '23505', 'uq_bookings_application', $sql$INSERT INTO bookings SELECT -6099, application_id,tour_id,tourists_count,agreed_unit_price,payment_mode,first_payment_deadline,final_payment_deadline,status,created_at FROM bookings WHERE booking_id=-6001$sql$);
    PERFORM pg_temp.expect_error('UNIQUE', 'uq_tourists_passport', '23505', 'uq_tourists_passport', $sql$UPDATE tourists SET passport_number='TEST-0001' WHERE tourist_id=-6002$sql$);
    PERFORM pg_temp.expect_error('FOREIGN KEY', 'fk_accounts_employee', '23503', 'fk_accounts_employee', $sql$UPDATE accounts SET employee_id=-6999 WHERE account_id=-6001$sql$);
    PERFORM pg_temp.expect_error('FOREIGN KEY', 'fk_accounts_role', '23503', 'fk_accounts_role', $sql$UPDATE accounts SET role_id=-6999 WHERE account_id=-6001$sql$);
    PERFORM pg_temp.expect_error('FOREIGN KEY', 'fk_tour_cities_tour', '23503', 'fk_tour_cities_tour', $sql$UPDATE tour_cities SET tour_id=-6999 WHERE tour_city_id=-6001$sql$);
    PERFORM pg_temp.expect_error('FOREIGN KEY', 'fk_hotels_city', '23503', 'fk_hotels_city', $sql$UPDATE hotels SET tour_city_id=-6999 WHERE hotel_id=-6001$sql$);
    PERFORM pg_temp.expect_error('FOREIGN KEY', 'fk_transfers_tour', '23503', 'fk_transfers_tour', $sql$UPDATE transfers SET tour_id=-6999 WHERE transfer_id=-6001$sql$);
    PERFORM pg_temp.expect_error('FOREIGN KEY', 'fk_excursions_city', '23503', 'fk_excursions_city', $sql$UPDATE excursions SET tour_city_id=-6999 WHERE excursion_id=-6001$sql$);
    PERFORM pg_temp.expect_error('FOREIGN KEY', 'fk_tour_guides_tour', '23503', 'fk_tour_guides_tour', $sql$UPDATE tour_guides SET tour_id=-6999 WHERE tour_id=-6001$sql$);
    PERFORM pg_temp.expect_error('FOREIGN KEY', 'fk_tour_guides_employee', '23503', 'fk_tour_guides_employee', $sql$UPDATE tour_guides SET employee_id=-6999 WHERE tour_id=-6001$sql$);
    PERFORM pg_temp.expect_error('FOREIGN KEY', 'fk_applications_client', '23503', 'fk_applications_client', $sql$UPDATE applications SET client_id=-6999 WHERE application_id=-6001$sql$);
    PERFORM pg_temp.expect_error('FOREIGN KEY', 'fk_applications_manager', '23503', 'fk_applications_manager', $sql$UPDATE applications SET manager_id=-6999 WHERE application_id=-6001$sql$);
    PERFORM pg_temp.expect_error('FOREIGN KEY', 'fk_bookings_application', '23503', 'fk_bookings_application', $sql$UPDATE bookings SET application_id=-6999 WHERE booking_id=-6001$sql$);
    PERFORM pg_temp.expect_error('FOREIGN KEY', 'fk_bookings_tour', '23503', 'fk_bookings_tour', $sql$UPDATE bookings SET tour_id=-6999 WHERE booking_id=-6001$sql$);
    PERFORM pg_temp.expect_error('FOREIGN KEY', 'fk_tourists_booking', '23503', 'fk_tourists_booking', $sql$UPDATE tourists SET booking_id=-6999 WHERE tourist_id=-6001$sql$);
    PERFORM pg_temp.expect_error('FOREIGN KEY', 'fk_payments_booking', '23503', 'fk_payments_booking', $sql$UPDATE payments SET booking_id=-6999 WHERE payment_id=-6001$sql$);
    PERFORM pg_temp.expect_error('FOREIGN KEY', 'fk_audit_logs_account', '23503', 'fk_audit_logs_account', $sql$UPDATE audit_logs SET actor_account_id=-6999 WHERE audit_id=-6001$sql$);
    PERFORM pg_temp.expect_error('NOT NULL', 'clients.last_name', '23502', 'last_name', $sql$UPDATE clients SET last_name=NULL WHERE client_id=-6001$sql$);
    PERFORM pg_temp.expect_error('NOT NULL', 'clients.first_name', '23502', 'first_name', $sql$UPDATE clients SET first_name=NULL WHERE client_id=-6001$sql$);
    PERFORM pg_temp.expect_error('NOT NULL', 'clients.phone', '23502', 'phone', $sql$UPDATE clients SET phone=NULL WHERE client_id=-6001$sql$);
    PERFORM pg_temp.expect_error('NOT NULL', 'clients.created_at', '23502', 'created_at', $sql$UPDATE clients SET created_at=NULL WHERE client_id=-6001$sql$);
    PERFORM pg_temp.expect_error('NOT NULL', 'employees.last_name', '23502', 'last_name', $sql$UPDATE employees SET last_name=NULL WHERE employee_id=-6001$sql$);
    PERFORM pg_temp.expect_error('NOT NULL', 'employees.first_name', '23502', 'first_name', $sql$UPDATE employees SET first_name=NULL WHERE employee_id=-6001$sql$);
    PERFORM pg_temp.expect_error('NOT NULL', 'roles.code', '23502', 'code', $sql$UPDATE roles SET code=NULL WHERE role_id=-6001$sql$);
    PERFORM pg_temp.expect_error('NOT NULL', 'roles.name', '23502', 'name', $sql$UPDATE roles SET name=NULL WHERE role_id=-6001$sql$);
    PERFORM pg_temp.expect_error('NOT NULL', 'accounts.employee_id', '23502', 'employee_id', $sql$UPDATE accounts SET employee_id=NULL WHERE account_id=-6001$sql$);
    PERFORM pg_temp.expect_error('NOT NULL', 'accounts.role_id', '23502', 'role_id', $sql$UPDATE accounts SET role_id=NULL WHERE account_id=-6001$sql$);
    PERFORM pg_temp.expect_error('NOT NULL', 'accounts.username', '23502', 'username', $sql$UPDATE accounts SET username=NULL WHERE account_id=-6001$sql$);
    PERFORM pg_temp.expect_error('NOT NULL', 'accounts.password_hash', '23502', 'password_hash', $sql$UPDATE accounts SET password_hash=NULL WHERE account_id=-6001$sql$);
    PERFORM pg_temp.expect_error('NOT NULL', 'accounts.is_active', '23502', 'is_active', $sql$UPDATE accounts SET is_active=NULL WHERE account_id=-6001$sql$);
    PERFORM pg_temp.expect_error('NOT NULL', 'accounts.created_at', '23502', 'created_at', $sql$UPDATE accounts SET created_at=NULL WHERE account_id=-6001$sql$);
    PERFORM pg_temp.expect_error('NOT NULL', 'tours.name', '23502', 'name', $sql$UPDATE tours SET name=NULL WHERE tour_id=-6001$sql$);
    PERFORM pg_temp.expect_error('NOT NULL', 'tours.country', '23502', 'country', $sql$UPDATE tours SET country=NULL WHERE tour_id=-6001$sql$);
    PERFORM pg_temp.expect_error('NOT NULL', 'tours.category', '23502', 'category', $sql$UPDATE tours SET category=NULL WHERE tour_id=-6001$sql$);
    PERFORM pg_temp.expect_error('NOT NULL', 'tours.start_at', '23502', 'start_at', $sql$UPDATE tours SET start_at=NULL WHERE tour_id=-6001$sql$);
    PERFORM pg_temp.expect_error('NOT NULL', 'tours.end_at', '23502', 'end_at', $sql$UPDATE tours SET end_at=NULL WHERE tour_id=-6001$sql$);
    PERFORM pg_temp.expect_error('NOT NULL', 'tours.capacity', '23502', 'capacity', $sql$UPDATE tours SET capacity=NULL WHERE tour_id=-6001$sql$);
    PERFORM pg_temp.expect_error('NOT NULL', 'tours.price_per_person', '23502', 'price_per_person', $sql$UPDATE tours SET price_per_person=NULL WHERE tour_id=-6001$sql$);
    PERFORM pg_temp.expect_error('NOT NULL', 'tours.status', '23502', 'status', $sql$UPDATE tours SET status=NULL WHERE tour_id=-6001$sql$);
    PERFORM pg_temp.expect_error('NOT NULL', 'tour_cities.tour_id', '23502', 'tour_id', $sql$UPDATE tour_cities SET tour_id=NULL WHERE tour_city_id=-6001$sql$);
    PERFORM pg_temp.expect_error('NOT NULL', 'tour_cities.city_name', '23502', 'city_name', $sql$UPDATE tour_cities SET city_name=NULL WHERE tour_city_id=-6001$sql$);
    PERFORM pg_temp.expect_error('NOT NULL', 'tour_cities.visit_order', '23502', 'visit_order', $sql$UPDATE tour_cities SET visit_order=NULL WHERE tour_city_id=-6001$sql$);
    PERFORM pg_temp.expect_error('NOT NULL', 'hotels.tour_city_id', '23502', 'tour_city_id', $sql$UPDATE hotels SET tour_city_id=NULL WHERE hotel_id=-6001$sql$);
    PERFORM pg_temp.expect_error('NOT NULL', 'hotels.name', '23502', 'name', $sql$UPDATE hotels SET name=NULL WHERE hotel_id=-6001$sql$);
    PERFORM pg_temp.expect_error('NOT NULL', 'hotels.address', '23502', 'address', $sql$UPDATE hotels SET address=NULL WHERE hotel_id=-6001$sql$);
    PERFORM pg_temp.expect_error('NOT NULL', 'hotels.check_in_date', '23502', 'check_in_date', $sql$UPDATE hotels SET check_in_date=NULL WHERE hotel_id=-6001$sql$);
    PERFORM pg_temp.expect_error('NOT NULL', 'hotels.check_out_date', '23502', 'check_out_date', $sql$UPDATE hotels SET check_out_date=NULL WHERE hotel_id=-6001$sql$);
    PERFORM pg_temp.expect_error('NOT NULL', 'transfers.tour_id', '23502', 'tour_id', $sql$UPDATE transfers SET tour_id=NULL WHERE transfer_id=-6001$sql$);
    PERFORM pg_temp.expect_error('NOT NULL', 'transfers.transport_type', '23502', 'transport_type', $sql$UPDATE transfers SET transport_type=NULL WHERE transfer_id=-6001$sql$);
    PERFORM pg_temp.expect_error('NOT NULL', 'transfers.departure_point', '23502', 'departure_point', $sql$UPDATE transfers SET departure_point=NULL WHERE transfer_id=-6001$sql$);
    PERFORM pg_temp.expect_error('NOT NULL', 'transfers.arrival_point', '23502', 'arrival_point', $sql$UPDATE transfers SET arrival_point=NULL WHERE transfer_id=-6001$sql$);
    PERFORM pg_temp.expect_error('NOT NULL', 'transfers.departure_at', '23502', 'departure_at', $sql$UPDATE transfers SET departure_at=NULL WHERE transfer_id=-6001$sql$);
    PERFORM pg_temp.expect_error('NOT NULL', 'transfers.arrival_at', '23502', 'arrival_at', $sql$UPDATE transfers SET arrival_at=NULL WHERE transfer_id=-6001$sql$);
    PERFORM pg_temp.expect_error('NOT NULL', 'excursions.tour_city_id', '23502', 'tour_city_id', $sql$UPDATE excursions SET tour_city_id=NULL WHERE excursion_id=-6001$sql$);
    PERFORM pg_temp.expect_error('NOT NULL', 'excursions.name', '23502', 'name', $sql$UPDATE excursions SET name=NULL WHERE excursion_id=-6001$sql$);
    PERFORM pg_temp.expect_error('NOT NULL', 'excursions.start_at', '23502', 'start_at', $sql$UPDATE excursions SET start_at=NULL WHERE excursion_id=-6001$sql$);
    PERFORM pg_temp.expect_error('NOT NULL', 'excursions.end_at', '23502', 'end_at', $sql$UPDATE excursions SET end_at=NULL WHERE excursion_id=-6001$sql$);
    PERFORM pg_temp.expect_error('NOT NULL', 'tour_guides.tour_id', '23502', 'tour_id', $sql$UPDATE tour_guides SET tour_id=NULL WHERE tour_id=-6001$sql$);
    PERFORM pg_temp.expect_error('NOT NULL', 'tour_guides.employee_id', '23502', 'employee_id', $sql$UPDATE tour_guides SET employee_id=NULL WHERE tour_id=-6001$sql$);
    PERFORM pg_temp.expect_error('NOT NULL', 'tour_guides.assigned_at', '23502', 'assigned_at', $sql$UPDATE tour_guides SET assigned_at=NULL WHERE tour_id=-6001$sql$);
    PERFORM pg_temp.expect_error('NOT NULL', 'applications.client_id', '23502', 'client_id', $sql$UPDATE applications SET client_id=NULL WHERE application_id=-6001$sql$);
    PERFORM pg_temp.expect_error('NOT NULL', 'applications.manager_id', '23502', 'manager_id', $sql$UPDATE applications SET manager_id=NULL WHERE application_id=-6001$sql$);
    PERFORM pg_temp.expect_error('NOT NULL', 'applications.desired_start_date', '23502', 'desired_start_date', $sql$UPDATE applications SET desired_start_date=NULL WHERE application_id=-6001$sql$);
    PERFORM pg_temp.expect_error('NOT NULL', 'applications.desired_end_date', '23502', 'desired_end_date', $sql$UPDATE applications SET desired_end_date=NULL WHERE application_id=-6001$sql$);
    PERFORM pg_temp.expect_error('NOT NULL', 'applications.tourists_count', '23502', 'tourists_count', $sql$UPDATE applications SET tourists_count=NULL WHERE application_id=-6001$sql$);
    PERFORM pg_temp.expect_error('NOT NULL', 'applications.max_budget', '23502', 'max_budget', $sql$UPDATE applications SET max_budget=NULL WHERE application_id=-6001$sql$);
    PERFORM pg_temp.expect_error('NOT NULL', 'applications.created_at', '23502', 'created_at', $sql$UPDATE applications SET created_at=NULL WHERE application_id=-6001$sql$);
    PERFORM pg_temp.expect_error('NOT NULL', 'bookings.application_id', '23502', 'application_id', $sql$UPDATE bookings SET application_id=NULL WHERE booking_id=-6001$sql$);
    PERFORM pg_temp.expect_error('NOT NULL', 'bookings.tour_id', '23502', 'tour_id', $sql$UPDATE bookings SET tour_id=NULL WHERE booking_id=-6001$sql$);
    PERFORM pg_temp.expect_error('NOT NULL', 'bookings.tourists_count', '23502', 'tourists_count', $sql$UPDATE bookings SET tourists_count=NULL WHERE booking_id=-6001$sql$);
    PERFORM pg_temp.expect_error('NOT NULL', 'bookings.agreed_unit_price', '23502', 'agreed_unit_price', $sql$UPDATE bookings SET agreed_unit_price=NULL WHERE booking_id=-6001$sql$);
    PERFORM pg_temp.expect_error('NOT NULL', 'bookings.payment_mode', '23502', 'payment_mode', $sql$UPDATE bookings SET payment_mode=NULL WHERE booking_id=-6001$sql$);
    PERFORM pg_temp.expect_error('NOT NULL', 'bookings.first_payment_deadline', '23502', 'first_payment_deadline', $sql$UPDATE bookings SET first_payment_deadline=NULL WHERE booking_id=-6001$sql$);
    PERFORM pg_temp.expect_error('NOT NULL', 'bookings.final_payment_deadline', '23502', 'final_payment_deadline', $sql$UPDATE bookings SET final_payment_deadline=NULL WHERE booking_id=-6001$sql$);
    PERFORM pg_temp.expect_error('NOT NULL', 'bookings.status', '23502', 'status', $sql$UPDATE bookings SET status=NULL WHERE booking_id=-6001$sql$);
    PERFORM pg_temp.expect_error('NOT NULL', 'bookings.created_at', '23502', 'created_at', $sql$UPDATE bookings SET created_at=NULL WHERE booking_id=-6001$sql$);
    PERFORM pg_temp.expect_error('NOT NULL', 'tourists.booking_id', '23502', 'booking_id', $sql$UPDATE tourists SET booking_id=NULL WHERE tourist_id=-6001$sql$);
    PERFORM pg_temp.expect_error('NOT NULL', 'tourists.last_name', '23502', 'last_name', $sql$UPDATE tourists SET last_name=NULL WHERE tourist_id=-6001$sql$);
    PERFORM pg_temp.expect_error('NOT NULL', 'tourists.first_name', '23502', 'first_name', $sql$UPDATE tourists SET first_name=NULL WHERE tourist_id=-6001$sql$);
    PERFORM pg_temp.expect_error('NOT NULL', 'tourists.birth_date', '23502', 'birth_date', $sql$UPDATE tourists SET birth_date=NULL WHERE tourist_id=-6001$sql$);
    PERFORM pg_temp.expect_error('NOT NULL', 'tourists.passport_country', '23502', 'passport_country', $sql$UPDATE tourists SET passport_country=NULL WHERE tourist_id=-6001$sql$);
    PERFORM pg_temp.expect_error('NOT NULL', 'tourists.passport_number', '23502', 'passport_number', $sql$UPDATE tourists SET passport_number=NULL WHERE tourist_id=-6001$sql$);
    PERFORM pg_temp.expect_error('NOT NULL', 'tourists.passport_issue_date', '23502', 'passport_issue_date', $sql$UPDATE tourists SET passport_issue_date=NULL WHERE tourist_id=-6001$sql$);
    PERFORM pg_temp.expect_error('NOT NULL', 'payments.booking_id', '23502', 'booking_id', $sql$UPDATE payments SET booking_id=NULL WHERE payment_id=-6001$sql$);
    PERFORM pg_temp.expect_error('NOT NULL', 'payments.operation_type', '23502', 'operation_type', $sql$UPDATE payments SET operation_type=NULL WHERE payment_id=-6001$sql$);
    PERFORM pg_temp.expect_error('NOT NULL', 'payments.amount', '23502', 'amount', $sql$UPDATE payments SET amount=NULL WHERE payment_id=-6001$sql$);
    PERFORM pg_temp.expect_error('NOT NULL', 'payments.created_at', '23502', 'created_at', $sql$UPDATE payments SET created_at=NULL WHERE payment_id=-6001$sql$);
    PERFORM pg_temp.expect_error('NOT NULL', 'audit_logs.action_type', '23502', 'action_type', $sql$UPDATE audit_logs SET action_type=NULL WHERE audit_id=-6001$sql$);
    PERFORM pg_temp.expect_error('NOT NULL', 'audit_logs.entity_type', '23502', 'entity_type', $sql$UPDATE audit_logs SET entity_type=NULL WHERE audit_id=-6001$sql$);
    PERFORM pg_temp.expect_error('NOT NULL', 'audit_logs.entity_id', '23502', 'entity_id', $sql$UPDATE audit_logs SET entity_id=NULL WHERE audit_id=-6001$sql$);
    PERFORM pg_temp.expect_error('NOT NULL', 'audit_logs.created_at', '23502', 'created_at', $sql$UPDATE audit_logs SET created_at=NULL WHERE audit_id=-6001$sql$);
    PERFORM pg_temp.expect_error('PRIMARY KEY', 'clients_pkey', '23505', 'clients_pkey', $sql$INSERT INTO clients (client_id,last_name,first_name,phone) VALUES (-6001,'Другой','Клиент','TEST-0002')$sql$);
    PERFORM pg_temp.expect_error('PRIMARY KEY', 'pk_tour_guides', '23505', 'pk_tour_guides', $sql$INSERT INTO tour_guides (tour_id,employee_id) VALUES (-6001,-6002)$sql$);
    PERFORM pg_temp.expect_error('RESTRICT', 'Удаление клиента с заявкой', '23503', 'fk_applications_client', $sql$DELETE FROM clients WHERE client_id=-6001$sql$);
    PERFORM pg_temp.expect_error('RESTRICT', 'Изменение ключа клиента с заявкой', '23503', 'fk_applications_client', $sql$UPDATE clients SET client_id=-6099 WHERE client_id=-6001$sql$);
    PERFORM pg_temp.expect_error('RESTRICT', 'Удаление заявки с бронью', '23503', 'fk_bookings_application', $sql$DELETE FROM applications WHERE application_id=-6001$sql$);
    PERFORM pg_temp.expect_error('RESTRICT', 'Изменение ключа заявки с бронью', '23503', 'fk_bookings_application', $sql$UPDATE applications SET application_id=-6099 WHERE application_id=-6001$sql$);
    PERFORM pg_temp.expect_error('ENUM', 'Недопустимая категория тура', '22P02', NULL, $sql$UPDATE tours SET category='INVALID' WHERE tour_id=-6001$sql$);
    PERFORM pg_temp.expect_error('ENUM', 'Недопустимый статус тура', '22P02', NULL, $sql$UPDATE tours SET status='INVALID' WHERE tour_id=-6001$sql$);
    PERFORM pg_temp.expect_error('ENUM', 'Недопустимый статус брони', '22P02', NULL, $sql$UPDATE bookings SET status='INVALID' WHERE booking_id=-6001$sql$);
    PERFORM pg_temp.expect_error('ENUM', 'Недопустимый режим оплаты', '22P02', NULL, $sql$UPDATE bookings SET payment_mode='INVALID' WHERE booking_id=-6001$sql$);
    PERFORM pg_temp.expect_error('ENUM', 'Недопустимый тип платежа', '22P02', NULL, $sql$UPDATE payments SET operation_type='INVALID' WHERE payment_id=-6001$sql$);
    PERFORM pg_temp.expect_error('CHECK', 'Платёж NaN', '23514', 'ck_payments_amount', $sql$UPDATE payments SET amount='NaN'::numeric WHERE payment_id=-6001$sql$);
    PERFORM pg_temp.expect_error('CHECK', 'Отрицательный платёж', '23514', 'ck_payments_amount', $sql$UPDATE payments SET amount=-100 WHERE payment_id=-6001$sql$);
END;
$$;

-- Подробные результаты (можно экспортировать в CSV из DBeaver)
SELECT test_no,category,test_name,expected_state,expected_object,
       actual_state,actual_object,result,diagnostic
FROM test_results ORDER BY test_no;

-- Сводный результат
SELECT COALESCE(category,'ИТОГО') AS category,
       count(*) AS total,
       count(*) FILTER (WHERE result='PASS') AS passed,
       count(*) FILTER (WHERE result='FAIL') AS failed,
       CASE WHEN bool_and(result='PASS') THEN 'PASS' ELSE 'FAIL' END AS result
FROM test_results
GROUP BY GROUPING SETS ((category),())
ORDER BY GROUPING(category),category;

ROLLBACK;
