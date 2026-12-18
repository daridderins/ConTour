-- ConTour | Положительные тесты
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

-- Дополнительные допустимые варианты: необязательная серия паспорта,
-- автономный инициатор аудита и возврат без подтверждения проверяются
-- в рамках декларативной схемы, без будущих бизнес-триггеров
UPDATE bookings SET status='CANCELLED_CLIENT' WHERE booking_id=-6001;
INSERT INTO payments (payment_id,booking_id,operation_type,amount,created_at,confirmed_at)
VALUES (-6002,-6001,'REFUND',25000,'2027-05-02 10:00+03',NULL);
-- Подтверждение возврата (проверка допустимого UPDATE).
UPDATE payments SET confirmed_at='2027-05-02 11:00+03' WHERE payment_id=-6002;
-- Сводный результат до отката.
SELECT table_name, expected_count, actual_count,
       CASE WHEN expected_count=actual_count THEN 'PASS' ELSE 'FAIL' END AS result
FROM (
    SELECT 'clients' AS table_name, 1 AS expected_count, count(*) AS actual_count FROM clients WHERE client_id BETWEEN -6004 AND -6001
UNION ALL
    SELECT 'employees' AS table_name, 3 AS expected_count, count(*) AS actual_count FROM employees WHERE employee_id BETWEEN -6004 AND -6001
UNION ALL
    SELECT 'roles' AS table_name, 4 AS expected_count, count(*) AS actual_count FROM roles WHERE role_id BETWEEN -6004 AND -6001
UNION ALL
    SELECT 'accounts' AS table_name, 2 AS expected_count, count(*) AS actual_count FROM accounts WHERE account_id BETWEEN -6004 AND -6001
UNION ALL
    SELECT 'tours' AS table_name, 1 AS expected_count, count(*) AS actual_count FROM tours WHERE tour_id BETWEEN -6004 AND -6001
UNION ALL
    SELECT 'tour_cities' AS table_name, 1 AS expected_count, count(*) AS actual_count FROM tour_cities WHERE tour_city_id BETWEEN -6004 AND -6001
UNION ALL
    SELECT 'hotels' AS table_name, 1 AS expected_count, count(*) AS actual_count FROM hotels WHERE hotel_id BETWEEN -6004 AND -6001
UNION ALL
    SELECT 'transfers' AS table_name, 1 AS expected_count, count(*) AS actual_count FROM transfers WHERE transfer_id BETWEEN -6004 AND -6001
UNION ALL
    SELECT 'excursions' AS table_name, 1 AS expected_count, count(*) AS actual_count FROM excursions WHERE excursion_id BETWEEN -6004 AND -6001
UNION ALL
    SELECT 'tour_guides' AS table_name, 1 AS expected_count, count(*) AS actual_count FROM tour_guides WHERE tour_id BETWEEN -6004 AND -6001
UNION ALL
    SELECT 'applications' AS table_name, 1 AS expected_count, count(*) AS actual_count FROM applications WHERE application_id BETWEEN -6004 AND -6001
UNION ALL
    SELECT 'bookings' AS table_name, 1 AS expected_count, count(*) AS actual_count FROM bookings WHERE booking_id BETWEEN -6004 AND -6001
UNION ALL
    SELECT 'tourists' AS table_name, 2 AS expected_count, count(*) AS actual_count FROM tourists WHERE tourist_id BETWEEN -6004 AND -6001
UNION ALL
    SELECT 'payments' AS table_name, 2 AS expected_count, count(*) AS actual_count FROM payments WHERE payment_id BETWEEN -6004 AND -6001
UNION ALL
    SELECT 'audit_logs' AS table_name, 2 AS expected_count, count(*) AS actual_count FROM audit_logs WHERE audit_id BETWEEN -6004 AND -6001
) AS results
ORDER BY table_name;

ROLLBACK;
