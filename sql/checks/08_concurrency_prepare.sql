-- Выполнять только на отдельной одноразовой базе contour_pr8_check после успешной проверки 165 тестов.
BEGIN;
SET LOCAL search_path=public;
DO $$ BEGIN
 IF current_database()<>'contour_pr8_check' THEN RAISE EXCEPTION 'Конкурентный тест разрешён только на contour_pr8_check'; END IF;
 IF get_available_seats(8)<>8 OR EXISTS(SELECT 1 FROM bookings WHERE application_id IN (31,32)) OR get_remaining_amount(10)<>85000 THEN RAISE EXCEPTION 'Нужен исходный набор ПР 7'; END IF;
 PERFORM set_config('contour.test_now','2026-11-30 12:00:00+03',true);
 PERFORM set_config('contour.actor_id','10',true);
 UPDATE tours SET capacity=8 WHERE tour_id=8;
END $$;
COMMIT;
SELECT tour_id,capacity,get_occupied_seats(tour_id) AS occupied,get_available_seats(tour_id) AS free_seats FROM tours WHERE tour_id=8;
