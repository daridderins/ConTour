"""Generate private credentials for a NEW Compose deployment only."""
import os
from pathlib import Path
from secrets import token_hex

root = Path(__file__).resolve().parents[1]
env = root / '.env'
keys = ['POSTGRES_PASSWORD', 'SECRET_KEY'] + [
    'DB_PASSWORD_' + role for role in
    ('AUTH', 'MANAGER', 'ACCOUNTANT', 'GUIDE', 'ADMIN', 'SYSTEM')
]
lines = ['DB_NAME=contour', 'DB_HOST=localhost', 'DB_PORT=5434',
         'COOKIE_SECURE=0', 'WORKER_INTERVAL=60']
lines.extend(f'{key}={token_hex(32)}' for key in keys)
try:
    fd = os.open(env, os.O_CREAT | os.O_EXCL | os.O_WRONLY, 0o600)
except FileExistsError:
    raise SystemExit('Existing .env preserved. See docs/SETUP.md.')
with os.fdopen(fd, 'w', encoding='ascii', newline='\n') as out:
    out.write('\n'.join(lines) + '\n')
print('Created local .env. Keep it private and retain it with the database volume.')
