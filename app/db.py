"""Data layer: six independent restricted PostgreSQL logins, no postgres access."""
import os
from contextlib import contextmanager
from datetime import datetime
from zoneinfo import ZoneInfo
import psycopg
from psycopg.rows import dict_row

ROLES = ('MANAGER', 'ACCOUNTANT', 'GUIDE', 'ADMIN')
SERVICES = (*ROLES, 'AUTH', 'SYSTEM')
TZ = ZoneInfo('Europe/Moscow')

class SessionInvalid(Exception):
    pass

def connect(role):
    if role not in SERVICES:
        raise ValueError('Неизвестная роль подключения')
    password = os.environ.get('DB_PASSWORD_' + role)
    if not password:
        raise RuntimeError('Не настроен пароль технической роли')
    return psycopg.connect(
        host=os.environ.get('DB_HOST', 'localhost'),
        port=int(os.environ.get('DB_PORT', '5433')),
        dbname=os.environ.get('DB_NAME', 'contour'),
        user='contour_login_' + role.lower(), password=password,
        connect_timeout=5, row_factory=dict_row,
        application_name='ConTour-' + role.lower(),
    )

@contextmanager
def transaction(role, actor=None):
    """One business operation = one DB transaction. A new connection avoids context leakage."""
    if role in ROLES and (not actor or actor['role'] != role):
        raise SessionInvalid()
    with connect(role) as conn:
        conn.execute('SET TRANSACTION ISOLATION LEVEL READ COMMITTED')
        conn.execute('SET LOCAL search_path = pg_catalog, public, pg_temp')
        conn.execute("SET LOCAL TIME ZONE 'Europe/Moscow'")
        conn.execute("SET LOCAL statement_timeout = '30s'")
        if actor:
            conn.execute("SELECT set_config('contour.actor_id', %s, true), set_config('contour.session_token', %s, true)", (str(actor['account_id']), actor['token']))
            try:
                conn.execute('SELECT public.contour_require_actor(%s)', (role,)).fetchone()
            except psycopg.Error as error:
                if error.sqlstate == '42501':
                    raise SessionInvalid() from None
                raise
        yield conn
        # psycopg connection context commits on success and rolls back on exception.

def rows(conn, query, params=()):
    return conn.execute(query, params).fetchall()

def one(conn, query, params=()):
    return conn.execute(query, params).fetchone()

def function(conn, name, *args):
    # Function names are only constants from the server code, never HTTP input.
    if name not in FUNCTION_NAMES:
        raise ValueError('Неизвестная функция')
    return rows(conn, f'SELECT * FROM public.{name}({", ".join(["%s"] * len(args))})', args)

def call(conn, name, *args):
    if name not in PROCEDURE_NAMES:
        raise ValueError('Неизвестная процедура')
    cur = conn.execute(f'CALL public.{name}({", ".join(["%s"] * len(args))})', args)
    return cur.fetchone() if cur.description is not None else None

FUNCTION_NAMES = frozenset('get_auth_credentials issue_session revoke_session contour_require_actor api_tour_catalog api_application_status get_manager_directory get_new_applications find_matching_tours get_booking_finance get_booking_history get_overdue_for_staff get_tour_program get_billing_bookings get_booking_payments get_pending_refunds get_guide_tours get_guide_tourists get_staff_accounts api_tour_readiness api_guide_conflict get_financial_report get_cancellation_report get_conversion_report get_occupancy_report get_audit_log'.split())
PROCEDURE_NAMES = frozenset('create_booking register_payment cancel_booking confirm_refund close_application open_tour cancel_tour cancel_unstarted_tour assign_guide unassign_guide block_account activate_account change_account_role log_auth_event process_expired_bookings process_tour_lifecycle start_tour complete_tour'.split())
