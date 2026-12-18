-- Only on the first initialization of an empty postgres:17 volume.
\set ON_ERROR_STOP on
\i /project/sql/baseline/01_create_tables.sql
\i /project/sql/baseline/02_insert_data.sql
\i /project/sql/baseline/08_install_all.sql
\i /project/sql/07_roles.sql
BEGIN;
SET LOCAL password_encryption = 'scram-sha-256';
\getenv pw DB_PASSWORD_AUTH
ALTER ROLE contour_login_auth PASSWORD :'pw';
\getenv pw DB_PASSWORD_MANAGER
ALTER ROLE contour_login_manager PASSWORD :'pw';
\getenv pw DB_PASSWORD_ACCOUNTANT
ALTER ROLE contour_login_accountant PASSWORD :'pw';
\getenv pw DB_PASSWORD_GUIDE
ALTER ROLE contour_login_guide PASSWORD :'pw';
\getenv pw DB_PASSWORD_ADMIN
ALTER ROLE contour_login_admin PASSWORD :'pw';
\getenv pw DB_PASSWORD_SYSTEM
ALTER ROLE contour_login_system PASSWORD :'pw';
\unset pw
COMMIT;
