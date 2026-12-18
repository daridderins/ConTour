-- ConTour | ПР №7 | PostgreSQL 17
-- Контрольный момент: 2026-11-30 12:00:00+03. Суммы в рублях.
-- Выполнять после 02_insert_data.sql. Запросы не изменяют данные.
-- Фиксированные параметры предназначены для демонстрации; в приложении передаются безопасно из серверного контекста.
-- Проверка количества строк и контрольного значения каждого запроса.
-- PASS только при совпадении обоих показателей; не является исчерпывающим сравнением всех полей.
WITH checks AS (
SELECT 'Q-01' AS query_id, 4::bigint AS expected_rows, count(*) AS actual_rows, '6,8,12,15'::text AS expected_value, (string_agg(tour_id::text,',' ORDER BY tour_id)) AS actual_value FROM (
SELECT tour_id, name, country, price_per_person, start_at FROM tours WHERE status='OPEN' AND category='EXCURSION' AND price_per_person<=100000 AND start_at>TIMESTAMPTZ '2026-11-30 12:00:00+03' ORDER BY price_per_person,tour_id
) q
UNION ALL
SELECT 'Q-02' AS query_id, 6::bigint AS expected_rows, count(*) AS actual_rows, '31,32,33,34,35,36'::text AS expected_value, (string_agg(application_id::text,',' ORDER BY application_id)) AS actual_value FROM (
SELECT a.application_id, concat_ws(' ',c.last_name,c.first_name,c.middle_name) AS client, concat_ws(' ',e.last_name,e.first_name,e.middle_name) AS manager, a.preferred_country,a.preferred_category,a.max_budget FROM applications a JOIN clients c USING(client_id) JOIN employees e ON e.employee_id=a.manager_id WHERE a.closed_at IS NULL AND NOT EXISTS (SELECT 1 FROM bookings b WHERE b.application_id=a.application_id) ORDER BY a.created_at,a.application_id
) q
UNION ALL
SELECT 'Q-03' AS query_id, 1::bigint AS expected_rows, count(*) AS actual_rows, '8:180000'::text AS expected_value, (string_agg(tour_id::text,',' ORDER BY tour_id)||':'||sum(total_price)::bigint::text) AS actual_value FROM (
WITH occupied AS (SELECT tour_id, sum(tourists_count) AS occupied FROM bookings WHERE status IN ('WAITING_PREPAYMENT','WAITING_FULL_PAYMENT','WAITING_BALANCE','PAID') GROUP BY tour_id)
SELECT t.tour_id,t.name,t.start_at,t.end_at,t.capacity-coalesce(o.occupied,0) AS free_seats,t.price_per_person*a.tourists_count AS total_price
FROM applications a CROSS JOIN tours t LEFT JOIN occupied o USING(tour_id)
WHERE a.application_id=31 AND a.closed_at IS NULL AND NOT EXISTS (SELECT 1 FROM bookings b WHERE b.application_id=a.application_id)
AND t.status='OPEN' AND t.start_at>TIMESTAMPTZ '2026-11-30 12:00:00+03'
AND (a.preferred_country IS NULL OR t.country=a.preferred_country)
AND (a.preferred_category IS NULL OR t.category=a.preferred_category)
AND (t.start_at AT TIME ZONE 'Europe/Moscow')::date>=a.desired_start_date AND (t.end_at AT TIME ZONE 'Europe/Moscow')::date<=a.desired_end_date
AND t.capacity-coalesce(o.occupied,0)>=a.tourists_count AND t.price_per_person*a.tourists_count<=a.max_budget
ORDER BY total_price,t.tour_id
) q
UNION ALL
SELECT 'Q-04' AS query_id, 2::bigint AS expected_rows, count(*) AS actual_rows, '1,26'::text AS expected_value, (string_agg(booking_id::text,',' ORDER BY booking_id)) AS actual_value FROM (
SELECT b.booking_id,t.name AS tour_name,b.status,b.created_at,b.agreed_unit_price*b.tourists_count AS total_price FROM bookings b JOIN applications a USING(application_id) JOIN clients c USING(client_id) JOIN tours t USING(tour_id) WHERE c.client_id=1 ORDER BY b.created_at DESC,b.booking_id
) q
UNION ALL
SELECT 'Q-05' AS query_id, 10::bigint AS expected_rows, count(*) AS actual_rows, '6:0'::text AS expected_value, (max(occupied) FILTER (WHERE tour_id=5)::text||':'||max(free_seats) FILTER (WHERE tour_id=5)::text) AS actual_value FROM (
SELECT t.tour_id,t.name,t.capacity,coalesce(sum(b.tourists_count),0) AS occupied,t.capacity-coalesce(sum(b.tourists_count),0) AS free_seats,round(100.0*coalesce(sum(b.tourists_count),0)/t.capacity,2) AS occupancy_pct FROM tours t LEFT JOIN bookings b ON b.tour_id=t.tour_id AND b.status IN ('WAITING_PREPAYMENT','WAITING_FULL_PAYMENT','WAITING_BALANCE','PAID') WHERE t.status='OPEN' GROUP BY t.tour_id,t.name,t.capacity ORDER BY occupancy_pct DESC,t.tour_id
) q
UNION ALL
SELECT 'Q-06' AS query_id, 5::bigint AS expected_rows, count(*) AS actual_rows, '107,114,115,157,158'::text AS expected_value, (string_agg(audit_id::text,',' ORDER BY audit_id)) AS actual_value FROM (
SELECT l.audit_id,l.created_at,coalesce(a.username,'Система') AS actor,l.actor_role,l.action_type,l.entity_type,l.entity_id,l.old_data->>'status' AS old_status,l.new_data->>'status' AS new_status,coalesce(l.new_data->>'amount',l.old_data->>'amount') AS amount,l.reason FROM audit_logs l LEFT JOIN accounts a ON a.account_id=l.actor_account_id WHERE (l.entity_type='Booking' AND l.entity_id=17) OR (l.entity_type IN ('Payment','Tourist') AND (l.old_data->>'booking_id'='17' OR l.new_data->>'booking_id'='17')) ORDER BY l.created_at,l.audit_id
) q
UNION ALL
SELECT 'Q-07' AS query_id, 20::bigint AS expected_rows, count(*) AS actual_rows, '85000'::text AS expected_value, (max(remaining) FILTER (WHERE booking_id=10)::bigint::text) AS actual_value FROM (
WITH finance AS (SELECT booking_id, sum(amount) FILTER (WHERE operation_type <> 'REFUND' AND confirmed_at IS NOT NULL) AS paid, sum(amount) FILTER (WHERE operation_type='REFUND' AND confirmed_at IS NOT NULL) AS refunded, sum(amount) FILTER (WHERE operation_type='REFUND' AND confirmed_at IS NULL) AS pending FROM payments GROUP BY booking_id) SELECT b.booking_id,b.status,b.agreed_unit_price*b.tourists_count AS total_price,coalesce(f.paid,0) AS paid,b.agreed_unit_price*b.tourists_count-coalesce(f.paid,0) AS remaining,round(100*coalesce(f.paid,0)/(b.agreed_unit_price*b.tourists_count),2) AS paid_pct FROM bookings b LEFT JOIN finance f USING(booking_id) WHERE b.status IN ('WAITING_PREPAYMENT','WAITING_FULL_PAYMENT','WAITING_BALANCE','PAID') ORDER BY b.booking_id
) q
UNION ALL
SELECT 'Q-08' AS query_id, 3::bigint AS expected_rows, count(*) AS actual_rows, '4,7,13'::text AS expected_value, (string_agg(booking_id::text,',' ORDER BY booking_id)) AS actual_value FROM (
WITH params AS (SELECT TIMESTAMPTZ '2026-11-30 12:00:00+03' AS as_of), due AS (SELECT booking_id,status,CASE WHEN status='WAITING_BALANCE' THEN final_payment_deadline ELSE first_payment_deadline END AS deadline FROM bookings WHERE status IN ('WAITING_PREPAYMENT','WAITING_FULL_PAYMENT','WAITING_BALANCE')) SELECT booking_id,status,deadline,p.as_of-deadline AS overdue_by FROM due CROSS JOIN params p WHERE deadline<p.as_of ORDER BY deadline,booking_id
) q
UNION ALL
SELECT 'Q-09' AS query_id, 1::bigint AS expected_rows, count(*) AS actual_rows, '150000'::text AS expected_value, (sum(amount)::bigint::text) AS actual_value FROM (
SELECT p.payment_id,b.booking_id,concat_ws(' ',c.last_name,c.first_name,c.middle_name) AS client,t.name AS tour_name,p.amount,p.created_at FROM payments p JOIN bookings b USING(booking_id) JOIN applications a USING(application_id) JOIN clients c USING(client_id) JOIN tours t USING(tour_id) WHERE p.operation_type='REFUND' AND p.confirmed_at IS NULL ORDER BY p.created_at,p.payment_id
) q
UNION ALL
SELECT 'Q-10' AS query_id, 15::bigint AS expected_rows, count(*) AS actual_rows, '2502500:150000'::text AS expected_value, (sum(net_receipts)::bigint::text||':'||sum(refunds_pending)::bigint::text) AS actual_value FROM (
WITH finance AS (SELECT booking_id, sum(amount) FILTER (WHERE operation_type <> 'REFUND' AND confirmed_at IS NOT NULL) AS paid, sum(amount) FILTER (WHERE operation_type='REFUND' AND confirmed_at IS NOT NULL) AS refunded, sum(amount) FILTER (WHERE operation_type='REFUND' AND confirmed_at IS NULL) AS pending FROM payments GROUP BY booking_id) SELECT t.tour_id,t.name,count(b.booking_id) AS booking_count,coalesce(sum(f.paid),0) AS receipts,coalesce(sum(f.refunded),0) AS refunds_paid,coalesce(sum(f.pending),0) AS refunds_pending,coalesce(sum(f.paid),0)-coalesce(sum(f.refunded),0) AS net_receipts FROM tours t LEFT JOIN bookings b USING(tour_id) LEFT JOIN finance f ON f.booking_id=b.booking_id GROUP BY t.tour_id,t.name ORDER BY net_receipts DESC,t.tour_id
) q
UNION ALL
SELECT 'Q-11' AS query_id, 3::bigint AS expected_rows, count(*) AS actual_rows, '6:12'::text AS expected_value, (sum(booking_count)::text||':'||sum(released_seats)::text) AS actual_value FROM (
SELECT status AS cancellation_reason,count(*) AS booking_count,sum(tourists_count) AS released_seats FROM bookings WHERE status IN ('CANCELLED_CLIENT','CANCELLED_NONPAYMENT','CANCELLED_AGENCY') GROUP BY status ORDER BY status
) q
UNION ALL
SELECT 'Q-12' AS query_id, 3::bigint AS expected_rows, count(*) AS actual_rows, '5,9,13'::text AS expected_value, (string_agg(tour_id::text,',' ORDER BY tour_id)) AS actual_value FROM (
SELECT t.tour_id,t.name,t.start_at,t.end_at,t.status FROM accounts a JOIN roles r USING(role_id) JOIN tour_guides g USING(employee_id) JOIN tours t USING(tour_id) WHERE a.username='guide6' AND a.is_active AND r.code='GUIDE' AND t.status IN ('OPEN','IN_PROGRESS') AND t.end_at>TIMESTAMPTZ '2026-11-30 12:00:00+03' ORDER BY t.start_at,t.tour_id
) q
UNION ALL
SELECT 'Q-13' AS query_id, 7::bigint AS expected_rows, count(*) AS actual_rows, '3'::text AS expected_value, (count(*) FILTER (WHERE event_type='Экскурсия')::text) AS actual_value FROM (
WITH authorized AS (SELECT t.tour_id,t.start_at FROM tours t JOIN tour_guides g USING(tour_id) JOIN accounts a USING(employee_id) JOIN roles r USING(role_id) WHERE t.tour_id=5 AND a.username='guide6' AND a.is_active AND r.code='GUIDE' AND t.status IN ('OPEN','IN_PROGRESS')), events AS (
SELECT 'Трансфер' AS event_type,departure_at AS event_at,departure_point||' — '||arrival_point AS detail,transfer_id AS event_id FROM transfers JOIN authorized USING(tour_id)
UNION ALL SELECT 'Экскурсия',e.start_at,e.name,e.excursion_id FROM excursions e JOIN tour_cities c USING(tour_city_id) JOIN authorized USING(tour_id)
UNION ALL SELECT 'Заселение',h.check_in_date::timestamp AT TIME ZONE 'Europe/Moscow',h.name,h.hotel_id FROM hotels h JOIN tour_cities c USING(tour_city_id) JOIN authorized USING(tour_id))
SELECT (event_at AT TIME ZONE 'Europe/Moscow')::date-(a.start_at AT TIME ZONE 'Europe/Moscow')::date+1 AS day_no,event_at,event_type,detail FROM events CROSS JOIN authorized a ORDER BY event_at,event_type,event_id
) q
UNION ALL
SELECT 'Q-14' AS query_id, 2::bigint AS expected_rows, count(*) AS actual_rows, '16,16'::text AS expected_value, (string_agg(booking_id::text,',' ORDER BY tourist_id)) AS actual_value FROM (
SELECT tr.tourist_id,b.booking_id,concat_ws(' ',tr.last_name,tr.first_name,tr.middle_name) AS tourist_name FROM tourists tr JOIN bookings b USING(booking_id) JOIN tours t USING(tour_id) WHERE t.tour_id=6 AND b.status='PAID' AND EXISTS (SELECT 1 FROM tour_guides g JOIN accounts a USING(employee_id) JOIN roles r USING(role_id) WHERE g.tour_id=t.tour_id AND a.username='guide7' AND a.is_active AND r.code='GUIDE') ORDER BY tourist_name,tr.tourist_id
) q
UNION ALL
SELECT 'Q-15' AS query_id, 10::bigint AS expected_rows, count(*) AS actual_rows, '1'::text AS expected_value, (count(*) FILTER (WHERE account_state='Заблокирован')::text) AS actual_value FROM (
SELECT e.employee_id,concat_ws(' ',e.last_name,e.first_name,e.middle_name) AS employee,r.name AS role_name,a.username,CASE WHEN a.account_id IS NULL THEN 'Нет аккаунта' WHEN a.is_active THEN 'Активен' ELSE 'Заблокирован' END AS account_state FROM employees e LEFT JOIN accounts a USING(employee_id) LEFT JOIN roles r USING(role_id) ORDER BY e.employee_id
) q
UNION ALL
SELECT 'Q-16' AS query_id, 12::bigint AS expected_rows, count(*) AS actual_rows, '101,112,115,117,119,121,140,142,144,158,160,162'::text AS expected_value, (string_agg(audit_id::text,',' ORDER BY audit_id)) AS actual_value FROM (
SELECT l.audit_id,l.created_at,a.username,l.entity_id AS booking_id,l.old_data->>'status' AS old_status,l.new_data->>'status' AS new_status,l.reason FROM audit_logs l JOIN accounts a ON a.account_id=l.actor_account_id WHERE l.actor_role='ACCOUNTANT' AND l.entity_type='Booking' AND l.action_type='UPDATE' AND l.created_at>=TIMESTAMPTZ '2026-11-25 00:00:00+03' AND l.created_at<=TIMESTAMPTZ '2026-11-30 12:00:00+03' ORDER BY l.created_at DESC,l.audit_id DESC
) q
UNION ALL
SELECT 'Q-17' AS query_id, 5::bigint AS expected_rows, count(*) AS actual_rows, '1,2,3,4,5'::text AS expected_value, (string_agg(client_id::text,',' ORDER BY client_id)) AS actual_value FROM (
SELECT c.client_id,concat_ws(' ',c.last_name,c.first_name,c.middle_name) AS client,count(b.booking_id) AS booking_count FROM clients c JOIN applications a USING(client_id) JOIN bookings b USING(application_id) GROUP BY c.client_id,c.last_name,c.first_name,c.middle_name HAVING count(b.booking_id)>=2 ORDER BY booking_count DESC,c.client_id
) q
UNION ALL
SELECT 'Q-18' AS query_id, 3::bigint AS expected_rows, count(*) AS actual_rows, '40:30'::text AS expected_value, (sum(applications_count)::text||':'||sum(booked_count)::text) AS actual_value FROM (
SELECT e.employee_id,concat_ws(' ',e.last_name,e.first_name,e.middle_name) AS manager,count(a.application_id) AS applications_count,count(b.booking_id) AS booked_count,round(100.0*count(b.booking_id)/count(a.application_id),2) AS conversion_pct FROM employees e JOIN applications a ON a.manager_id=e.employee_id LEFT JOIN bookings b USING(application_id) GROUP BY e.employee_id,e.last_name,e.first_name,e.middle_name ORDER BY conversion_pct DESC,e.employee_id
) q
UNION ALL
SELECT 'Q-19' AS query_id, 4::bigint AS expected_rows, count(*) AS actual_rows, '10'::text AS expected_value, (sum(tour_count)::text) AS actual_value FROM (
SELECT category,count(*) AS tour_count,min(price_per_person) AS min_price,max(price_per_person) AS max_price,round(avg(price_per_person),2) AS avg_price FROM tours WHERE status='OPEN' GROUP BY category ORDER BY category
) q
UNION ALL
SELECT 'Q-20' AS query_id, 7::bigint AS expected_rows, count(*) AS actual_rows, '48'::text AS expected_value, (sum(tourists_count)::text) AS actual_value FROM (
WITH demand AS (SELECT t.country,sum(b.tourists_count) AS tourists_count FROM tours t JOIN bookings b USING(tour_id) WHERE b.status NOT IN ('CANCELLED_CLIENT','CANCELLED_NONPAYMENT','CANCELLED_AGENCY') GROUP BY t.country) SELECT country,tourists_count,rank() OVER (ORDER BY tourists_count DESC) AS popularity_rank FROM demand ORDER BY popularity_rank,country
) q
)
SELECT query_id,expected_rows,actual_rows,expected_value,actual_value,CASE WHEN expected_rows=actual_rows AND expected_value IS NOT DISTINCT FROM actual_value THEN 'PASS' ELSE 'FAIL' END AS result FROM checks ORDER BY query_id;
