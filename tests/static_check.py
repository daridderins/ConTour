"""Offline contract check; Python stdlib only. Does not connect to PostgreSQL."""
import ast, importlib.util, re, sys, tempfile, types, hashlib, csv
from pathlib import Path
from decimal import Decimal
from zoneinfo import ZoneInfo
from datetime import datetime
ROOT=Path(__file__).resolve().parents[1]
# Load form definitions without importing Flask or psycopg.
pkg=types.ModuleType('app'); pkg.__path__=[str(ROOT/'app')]; sys.modules['app']=pkg
fake=types.ModuleType('app.db'); fake.TZ=ZoneInfo('Europe/Moscow'); fake.rows=lambda *args:[]; sys.modules['app.db']=fake
from app.catalog import RESOURCES, F, parse, CATEGORIES
from app.sessions import Store
checks=[]
def check(title, result):
    checks.append((title,bool(result)))
    print(('PASS' if result else 'FAIL')+'  '+title)

for p in (ROOT/'app').glob('*.py'):
    ast.parse(p.read_text(encoding='utf-8')); check('Python syntax: '+p.name,True)
roles=(ROOT/'sql'/'07_roles.sql').read_text(encoding='utf-8')
source=(ROOT/'app'/'__init__.py').read_text(encoding='utf-8')+(ROOT/'app'/'worker.py').read_text(encoding='utf-8')+(ROOT/'app'/'db.py').read_text(encoding='utf-8')
for key,r in RESOURCES.items():
    for method in ('INSERT','UPDATE'):
        m=re.search(rf'GRANT {method} \(([^)]+)\) ON TABLE public\.{key} TO contour_{r.role.lower()};',roles)
        allowed=set(m.group(1).split(',')) if m else set()
        fields={('password_hash' if f.name=='password' else f.name) for f in r.fields if method=='INSERT' or not f.immutable}
        check(f'{r.role} {method} {key} exact column allowlist',allowed==fields)
    if r.delete: check('DELETE grant '+key, f'GRANT DELETE ON TABLE public.{key} TO contour_{r.role.lower()};' in roles)
for role in ('manager','accountant','guide','admin','system','auth'):
    blocks=re.findall(r'FOREACH v IN ARRAY ARRAY\[(.*?)\] LOOP\s+.*?GRANT EXECUTE ON %s public.%I\(%s\) TO contour_'+role+r"'",roles,re.S)
    # Check via concrete grant block rather than taking names from the source allowlist alone.
    candidates=[]
    for match in re.finditer(r"FOREACH v IN ARRAY ARRAY\[(.*?)\] LOOP(.*?)END LOOP;",roles,re.S):
        if f'TO contour_{role}\'' in match.group(2): candidates+=re.findall(r"'([a-z_]+)'",match.group(1))
    actual_code=(ROOT/'app'/'__init__.py').read_text(encoding='utf-8')+(ROOT/'app'/'worker.py').read_text(encoding='utf-8')
    indirect={'process_expired_bookings','start_tour','complete_tour'}
    check(f'{role}: all {len(candidates)} granted routines used directly or by lifecycle', bool(candidates) and all(c in actual_code or c=='contour_require_actor' or (role=='system' and c in indirect) for c in candidates))

for val in ('0','-1','NaN','Infinity','10.001','10000000000'):
    try: parse(F('amount','money'),val); result=False
    except ValueError: result=True
    check('Invalid payment '+val+' rejected by form',result)
check('Decimal exact kopecks',parse(F('amount','money'),'85000,01')==Decimal('85000.01'))
check('Moscow datetime conversion',parse(F('start_at','datetime'),'2027-01-15T10:00').utcoffset().total_seconds()==10800)
try: parse(F('category','enum',options=CATEGORIES),'UNKNOWN'); good=False
except ValueError: good=True
check('Enum allowlist',good)
try: parse(F('last_name'),'  '); good=False
except ValueError: good=True
check('Required fields',good)
with tempfile.TemporaryDirectory() as tmp:
    store=Store(Path(tmp)/'s.sqlite3')
    sid=store.put({'account_id':6,'employee_id':6,'username':'guide6','role_code':'GUIDE'},'TEST-TOKEN')
    check('Browser SID differs from DB token',sid!='TEST-TOKEN')
    check('Server-side session round trip',store.get(sid)['token']=='TEST-TOKEN')
    store.delete(sid); check('Session deletion',store.get(sid) is None)
seed=(ROOT/'sql'/'baseline'/'02_insert_data.sql').read_text(encoding='utf-8')
m=re.search(r"'manager1', 'pbkdf2:sha256:(\d+)\$([^$]+)\$([0-9a-f]+)'",seed)
check('Demo password matches seeded PBKDF2 hash',bool(m) and hashlib.pbkdf2_hmac('sha256',b'ContourDemo2026!',m[2].encode(),int(m[1])).hex()==m[3])
print(f'\n{sum(v for _,v in checks)}/{len(checks)} offline checks passed; no database or HTTP execution.')
raise SystemExit(0 if all(v for _,v in checks) else 1)
