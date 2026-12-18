-- ConTour | ПР №7 | Только чтение.
-- Проверка объёма тестового набора.
SELECT table_name, expected_count, actual_count, CASE WHEN expected_count=actual_count THEN 'PASS' ELSE 'FAIL' END AS result
FROM (
SELECT 'roles' AS table_name, 4 AS expected_count, count(*) AS actual_count FROM roles
UNION ALL
SELECT 'employees' AS table_name, 10 AS expected_count, count(*) AS actual_count FROM employees
UNION ALL
SELECT 'accounts' AS table_name, 10 AS expected_count, count(*) AS actual_count FROM accounts
UNION ALL
SELECT 'clients' AS table_name, 25 AS expected_count, count(*) AS actual_count FROM clients
UNION ALL
SELECT 'tours' AS table_name, 15 AS expected_count, count(*) AS actual_count FROM tours
UNION ALL
SELECT 'tour_cities' AS table_name, 33 AS expected_count, count(*) AS actual_count FROM tour_cities
UNION ALL
SELECT 'hotels' AS table_name, 33 AS expected_count, count(*) AS actual_count FROM hotels
UNION ALL
SELECT 'transfers' AS table_name, 33 AS expected_count, count(*) AS actual_count FROM transfers
UNION ALL
SELECT 'excursions' AS table_name, 48 AS expected_count, count(*) AS actual_count FROM excursions
UNION ALL
SELECT 'tour_guides' AS table_name, 18 AS expected_count, count(*) AS actual_count FROM tour_guides
UNION ALL
SELECT 'applications' AS table_name, 40 AS expected_count, count(*) AS actual_count FROM applications
UNION ALL
SELECT 'bookings' AS table_name, 30 AS expected_count, count(*) AS actual_count FROM bookings
UNION ALL
SELECT 'tourists' AS table_name, 60 AS expected_count, count(*) AS actual_count FROM tourists
UNION ALL
SELECT 'payments' AS table_name, 34 AS expected_count, count(*) AS actual_count FROM payments
UNION ALL
SELECT 'audit_logs' AS table_name, 187 AS expected_count, count(*) AS actual_count FROM audit_logs
) s ORDER BY table_name;

-- Проверка распределения состояний (восемь согласованных статусов).
SELECT status, count(*) AS booking_count
FROM bookings GROUP BY status ORDER BY status;

-- Проверка смысловой целостности. Контрольный момент не зависит от часов ПК.
-- В каждой строке сравнивается фактическое число нарушений/сценариев с ожидаемым.
WITH
params AS (SELECT TIMESTAMPTZ '2026-11-30 12:00:00+03' AS as_of),
finance AS (
    SELECT booking_id,
           sum(amount) FILTER (WHERE operation_type <> 'REFUND' AND confirmed_at IS NOT NULL) AS paid,
           sum(amount) FILTER (WHERE operation_type = 'REFUND') AS refunded
    FROM payments GROUP BY booking_id
),
b AS (
    SELECT b.*, t.start_at, t.status AS tour_state,
           b.agreed_unit_price*b.tourists_count AS total,
           coalesce(f.paid,0) AS paid, coalesce(f.refunded,0) AS refunded
    FROM bookings b JOIN tours t USING(tour_id) LEFT JOIN finance f USING(booking_id)
),
latest_status AS (
    SELECT DISTINCT ON (entity_id) entity_id, new_data->>'status' AS status, created_at
    FROM audit_logs WHERE entity_type='Booking' AND new_data ? 'status'
    ORDER BY entity_id, created_at DESC, audit_id DESC
),
checks AS (
    SELECT '01. Переполнение тура' AS scenario, 0::bigint AS expected,
      count(*) AS actual FROM tours t WHERE capacity < (
        SELECT coalesce(sum(tourists_count),0) FROM bookings b WHERE b.tour_id=t.tour_id
          AND b.status NOT IN ('CANCELLED_CLIENT','CANCELLED_NONPAYMENT','CANCELLED_AGENCY'))
    UNION ALL
    SELECT '02. Несогласованность режима и сроков',0,count(*) FROM b
      WHERE (payment_mode='FULL') <> (start_at-created_at<=interval '14 days')
         OR first_payment_deadline <> CASE WHEN payment_mode='FULL' THEN least(created_at+interval '24 hours',start_at) ELSE least(created_at+interval '48 hours',start_at-interval '336 hours') END
         OR final_payment_deadline <> CASE WHEN payment_mode='FULL' THEN least(created_at+interval '24 hours',start_at) ELSE start_at-interval '336 hours' END
    UNION ALL
    SELECT '03. Несогласованность суммы и статуса',0,count(*) FROM b
      WHERE paid>total OR refunded>paid
         OR (status IN ('WAITING_PREPAYMENT','WAITING_FULL_PAYMENT') AND paid<>0)
         OR (status='WAITING_BALANCE' AND (paid<total*0.5 OR paid>=total))
         OR (status IN ('PAID','COMPLETED') AND paid<>total)
         OR (status='CANCELLED_NONPAYMENT' AND refunded<>0)
         OR (status='CANCELLED_AGENCY' AND refunded<>paid)
    UNION ALL
    SELECT '04. Туристы: несоответствие числа мест',0,count(*) FROM b
      WHERE tourists_count<>(SELECT count(*) FROM tourists t WHERE t.booking_id=b.booking_id)
    UNION ALL
    SELECT '05. Пересечение назначений гидов',0,count(*) FROM tour_guides g1 JOIN tour_guides g2
      ON g1.employee_id=g2.employee_id AND g1.tour_id<g2.tour_id
      JOIN tours t1 ON t1.tour_id=g1.tour_id JOIN tours t2 ON t2.tour_id=g2.tour_id
      WHERE t1.status<>'CANCELLED' AND t2.status<>'CANCELLED'
      AND t1.start_at<t2.end_at AND t2.start_at<t1.end_at
    UNION ALL
    SELECT '06. Назначения сотрудников не на своей роли',0,count(*) FROM (
       SELECT a.manager_id AS employee_id,'MANAGER' AS required_role FROM applications a
       UNION ALL SELECT employee_id,'GUIDE' FROM tour_guides
    ) x LEFT JOIN accounts a USING(employee_id) LEFT JOIN roles r USING(role_id)
    WHERE r.code IS DISTINCT FROM x.required_role
    UNION ALL
    SELECT '07. Открытые туры без маршрута или гида',0,count(*) FROM tours t WHERE status='OPEN'
      AND (NOT EXISTS (SELECT 1 FROM tour_cities c WHERE c.tour_id=t.tour_id)
        OR NOT EXISTS (SELECT 1 FROM tour_guides g WHERE g.tour_id=t.tour_id))
    UNION ALL
    SELECT '08. Текущий статус не совпадает с аудитом',0,count(*) FROM bookings b
      LEFT JOIN latest_status l ON l.entity_id=b.booking_id WHERE b.status::text IS DISTINCT FROM l.status
    UNION ALL
    SELECT '09. Закрытые заявки с бронью',0,count(*) FROM applications a JOIN bookings b USING(application_id) WHERE a.closed_at IS NOT NULL
    UNION ALL
    SELECT '10. Просроченные активные брони (намеренно)',3,count(*) FROM b CROSS JOIN params p
      WHERE (status IN ('WAITING_PREPAYMENT','WAITING_FULL_PAYMENT') AND first_payment_deadline<p.as_of)
         OR (status='WAITING_BALANCE' AND final_payment_deadline<p.as_of)
    UNION ALL
    SELECT '11. Возвраты, ожидающие выплаты',1,count(*) FROM payments WHERE operation_type='REFUND' AND confirmed_at IS NULL
    UNION ALL
    SELECT '12. Новые заявки без брони',6,count(*) FROM applications a WHERE closed_at IS NULL AND NOT EXISTS (SELECT 1 FROM bookings b WHERE b.application_id=a.application_id)
    UNION ALL
    SELECT '13. Возвраты клиенту не по регламенту',0,count(*) FROM b LEFT JOIN latest_status l ON l.entity_id=b.booking_id
      WHERE b.status='CANCELLED_CLIENT' AND (l.created_at IS NULL OR refunded<>round(paid*CASE WHEN start_at-l.created_at>interval '24 hours' THEN 0.5 ELSE 0.25 END,2))
    UNION ALL
    SELECT '14. Оплаты после соответствующего срока',0,count(*) FROM payments p JOIN b USING(booking_id)
      WHERE operation_type<>'REFUND' AND (p.confirmed_at>CASE WHEN operation_type='BALANCE_PAYMENT' THEN b.final_payment_deadline ELSE b.first_payment_deadline END OR p.confirmed_at<b.created_at)
    UNION ALL
    SELECT '15. События после контрольного момента',0,count(*) FROM audit_logs CROSS JOIN params WHERE created_at>as_of
)
SELECT scenario, expected, actual, CASE WHEN expected=actual THEN 'PASS' ELSE 'FAIL' END AS result
FROM checks ORDER BY scenario;
