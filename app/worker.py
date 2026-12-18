"""Independent system executor. All business rules are in PostgreSQL."""
import logging
import os
import signal
import threading
from .db import transaction, call
import psycopg

logging.basicConfig(level=logging.INFO,format='%(asctime)s %(levelname)s %(message)s')
stop=threading.Event()
for sig in (signal.SIGINT,signal.SIGTERM): signal.signal(sig,lambda *_:stop.set())
interval=max(10,int(os.environ.get('WORKER_INTERVAL','60')))

def run_once():
    with transaction('SYSTEM') as conn: call(conn,'process_tour_lifecycle')
    logging.info('Lifecycle transaction committed')

def main():
    logging.info('ConTour worker started, interval=%s s',interval)
    while not stop.is_set():
        try: run_once()
        except psycopg.Error as error: logging.warning('Lifecycle rolled back: SQLSTATE=%s',error.sqlstate or 'connection')
        except Exception: logging.warning('Lifecycle not executed; check configuration')
        stop.wait(interval)

if __name__=='__main__': main()
