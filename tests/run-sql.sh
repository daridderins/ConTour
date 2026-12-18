#!/bin/sh
# Runs inside a disposable postgres:17 container as the postgres OS user.
set -eu
export LC_ALL=C.UTF-8 PGCLIENTENCODING=UTF8
work=$(mktemp -d)
export PGHOST="$work" PGUSER=postgres PGDATABASE=contour_pr9_check
initdb --no-locale -E UTF8 --auth-local=trust --auth-host=reject -D "$work/data" >/dev/null
pg_ctl -D "$work/data" -o "-k $work -c listen_addresses='' -c timezone=Europe/Moscow" -l "$work/server.log" -w start
trap 'pg_ctl -D "$work/data" -m fast -w stop' EXIT
createdb "$PGDATABASE"
run() {
    echo "--- $1"
    psql -X -v ON_ERROR_STOP=1 -Atq -f "/project/sql/$1.sql" >"$work/out"
    if grep -E '(^|[|])FAIL([|]|$)' "$work/out"; then exit 1; fi
    if [ "$#" = 2 ]; then
        grep -E "$2" "$work/out" || { echo "Missing expected result in $1"; exit 1; }
    fi
}
run baseline/01_create_tables
run checks/01_verify_structure
run checks/01_test_positive
run checks/01_test_negative '^ИТОГО[|]140[|]140[|]0[|]PASS$'
run baseline/02_insert_data
run baseline/02_verify_data
run baseline/03_queries
run baseline/03_verify_queries
test "$(grep -Ec '^Q-[0-9]+[|].*[|]PASS$' "$work/out")" = 20
echo '20 queries passed'
run baseline/08_install_all
run checks/08_verify_objects
run 07_roles
run 07_verify_roles
run 07_test_access '^ИТОГО[|]120[|]120[|]120[|]0[|]0[|]PASS$'
run baseline/06_test_all '^ИТОГО[|]165[|]165[|]165[|]0[|]0[|]0[|]PASS$'
echo 'SQL checks complete'
