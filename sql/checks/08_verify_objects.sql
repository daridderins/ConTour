-- ConTour | ПР 8: фактический состав объектов. Только чтение.
SELECT current_database() AS database_name, current_setting('server_version') AS postgresql_version;
SELECT CASE WHEN p.prokind='p' THEN 'PROCEDURE' WHEN p.prorettype='pg_catalog.trigger'::regtype THEN 'TRIGGER FUNCTION' ELSE 'FUNCTION' END AS object_type,
 count(*) AS actual_count
FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
WHERE n.nspname='public' AND p.prokind IN ('f','p')
GROUP BY 1
UNION ALL
SELECT 'TRIGGER',count(*) FROM pg_trigger g JOIN pg_class c ON c.oid=g.tgrelid JOIN pg_namespace n ON n.oid=c.relnamespace WHERE n.nspname='public' AND NOT g.tgisinternal
ORDER BY object_type;
SELECT CASE WHEN p.prokind='p' THEN 'PROCEDURE' WHEN p.prorettype='pg_catalog.trigger'::regtype THEN 'TRIGGER FUNCTION' ELSE 'FUNCTION' END AS object_type,
 p.proname AS name,pg_get_function_identity_arguments(p.oid) AS parameters,
 CASE WHEN p.prokind='p' THEN NULL ELSE pg_get_function_result(p.oid) END AS result_type
FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
WHERE n.nspname='public' AND p.prokind IN ('f','p') ORDER BY 1,2;
SELECT c.relname AS table_name,g.tgname AS trigger_name,p.proname AS trigger_function,pg_get_triggerdef(g.oid,true) AS definition
FROM pg_trigger g JOIN pg_class c ON c.oid=g.tgrelid JOIN pg_namespace n ON n.oid=c.relnamespace JOIN pg_proc p ON p.oid=g.tgfoid
WHERE n.nspname='public' AND NOT g.tgisinternal ORDER BY 1,2;
