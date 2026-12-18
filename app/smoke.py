"""Optional smoke check against the actual running HTTP app; records login/logout audit only."""
import argparse
import getpass
from http.cookiejar import CookieJar
from html.parser import HTMLParser
from urllib.request import build_opener, HTTPCookieProcessor, Request
from urllib.parse import urlencode, urlsplit
from urllib.error import HTTPError, URLError

class Hidden(HTMLParser):
    def __init__(self): super().__init__(); self.csrf=None
    def handle_starttag(self,tag,attrs):
        data=dict(attrs)
        if tag=='input' and data.get('name')=='_csrf': self.csrf=data.get('value')

def token(html):
    parser=Hidden(); parser.feed(html)
    if not parser.csrf: raise AssertionError('No CSRF field')
    return parser.csrf

def main():
    ap=argparse.ArgumentParser(description=__doc__); ap.add_argument('--url',default='http://127.0.0.1:8000'); args=ap.parse_args()
    root=args.url.rstrip('/'); password=getpass.getpass('Demo employee password: ')
    records=[]
    def check(title, predicate):
        records.append((title,bool(predicate))); print(('PASS' if predicate else 'FAIL')+' '+title)
    def visit(opener,path,form=None):
        req=Request(root+path,data=urlencode(form).encode() if form is not None else None,headers={'Accept':'text/html,application/json'})
        try:
            with opener.open(req,timeout=40) as res: return res.status,res.read().decode('utf-8'),urlsplit(res.url).path
        except HTTPError as err: return err.code,err.read().decode('utf-8'),urlsplit(err.url).path
    def browser(): return build_opener(HTTPCookieProcessor(CookieJar()))
    try:
        b=browser(); code,body,path=visit(b,'/health'); check('PostgreSQL AUTH connection',code==200 and 'ok' in body)
        code,body,path=visit(b,'/bookings'); check('Guest redirected to login',path=='/login')
        code,body,path=visit(b,'/login',{'username':'manager1','password':password}); check('POST without CSRF rejected',code==400)
        for username,allowed,forbidden in (
            ('manager1',['/records/clients','/records/applications','/tours','/bookings','/overdue','/reports?report=conversion'],['/audit','/refunds','/records/accounts']),
            ('accountant4',['/bookings','/refunds','/overdue','/reports?report=finance'],['/records/clients','/audit','/records/accounts']),
            ('guide6',['/tours'],['/bookings','/audit','/reports','/records/clients']),
            ('admin10',['/tours','/records/employees','/records/accounts','/audit','/reports?report=finance'],['/records/clients','/bookings','/refunds']),
        ):
            b=browser(); code,body,path=visit(b,'/login'); code,body,path=visit(b,'/login',{'username':username,'password':password,'_csrf':token(body)})
            success=code==200 and path=='/' and 'Рабочий стол' in body
            check(username+' login',success)
            if not success: continue
            csrf=token(body)
            for path in allowed:
                code,body,actual=visit(b,path); check(username+' GET '+path,code==200 and actual!='/login')
            for path in forbidden:
                code,body,actual=visit(b,path); check(username+' denied '+path,code==403)
            code,body,path=visit(b,'/logout',{'_csrf':csrf}); check(username+' logout',code==200 and path=='/login')
        b=browser(); code,body,path=visit(b,'/login'); code,body,path=visit(b,'/login',{'username':'accountant5','password':password,'_csrf':token(body)}); check('Blocked accountant5 denied',code==401)
        b=browser(); code,body,path=visit(b,'/login'); code,body,path=visit(b,'/login',{'username':'manager1','password':'deliberately-invalid-password','_csrf':token(body)}); check('Wrong password denied',code==401)
    except (URLError,TimeoutError,AssertionError) as err:
        check('HTTP smoke execution completed',False); print('Diagnostic:',type(err).__name__,str(err))
    print(f'{sum(v for _,v in records)}/{len(records)} HTTP smoke checks passed. Domain mutations not tested.')
    raise SystemExit(0 if records and all(v for _,v in records) else 1)

if __name__=='__main__': main()
