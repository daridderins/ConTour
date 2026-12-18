"""ConTour: server-rendered, role-aware Flask application."""
import os
import secrets
import hmac
import json
from datetime import date, datetime, timedelta
from decimal import Decimal
from pathlib import Path
from urllib.parse import urlsplit
from dataclasses import replace
from flask import Flask, abort, flash, g, redirect, render_template, request, session, url_for
from werkzeug.security import check_password_hash, generate_password_hash
import psycopg
from . import db
from .sessions import Store
from .catalog import (RESOURCES, ROLE_LABELS, LABELS, VALUES, MONEY, CATEGORIES, BOOKING_STATES, TOUR_STATES, ACTIVE_BOOKINGS, F, parse, choices, input_value)

NAV = {
 'MANAGER': [('Рабочий стол','dashboard',{}),('Клиенты','resource_list',{'key':'clients'}),('Заявки','resource_list',{'key':'applications'}),('Туры','tour_list',{}),('Бронирования','booking_list',{}),('Просрочки','overdue',{}),('Отчёты','reports',{})],
 'ACCOUNTANT': [('Рабочий стол','dashboard',{}),('Бронирования и оплата','booking_list',{}),('Возвраты','refunds',{}),('Просрочки','overdue',{}),('Отчёты','reports',{})],
 'GUIDE': [('Рабочий стол','dashboard',{}),('Мои поездки','tour_list',{})],
 'ADMIN': [('Рабочий стол','dashboard',{}),('Туры и маршруты','tour_list',{}),('Сотрудники','resource_list',{'key':'employees'}),('Учётные записи','resource_list',{'key':'accounts'}),('Журнал действий','audit',{}),('Отчёты','reports',{})],
}
REPORTS = {
 'occupancy': ('Заполненность групп','get_occupancy_report',['tour_id','tour_name','capacity','occupied','free_seats','occupancy_pct'],'Туры, начинающиеся в выбранном периоде. Заполненность отражает текущее состояние броней.'),
 'finance': ('Денежные поступления','get_financial_report',['tour_id','tour_name','receipts','refunds_paid','net_receipts','refunds_pending'],'Фактические поступления и выплаты за период. Обязательства по возвратам — на конец периода; это не расчёт прибыли.'),
 'cancellations': ('Причины отмен','get_cancellation_report',['cause','booking_count','released_seats'],'События отмены по времени, зафиксированному в журнале.'),
 'conversion': ('Конверсия заявок','get_conversion_report',['manager_id','manager_name','applications_count','booked_count','conversion_pct'],'Заявки, созданные за период, и бронирования по ним к окончанию периода.'),
}
REPORT_ACCESS = {'MANAGER': ['occupancy','cancellations','conversion'], 'ACCOUNTANT':['finance','occupancy','cancellations'], 'ADMIN':['occupancy','finance','cancellations','conversion']}
BOOKING_COLUMNS = ['booking_id','client_name','tour_name','tourists_count','status','first_payment_deadline','final_payment_deadline']
BILLING_COLUMNS = ['booking_id','client_name','tour_name','status','total','paid','remaining']
TOUR_COLUMNS = ['tour_id','tour_name','country','category','start_at','end_at','price_per_person','capacity','free_seats','status']
GUIDE_COLUMNS = ['tour_id','tour_name','start_at','end_at','occupied','capacity','status']
PROGRAM_COLUMNS = ['day_no','event_at','event_type','detail']
HISTORY_COLUMNS = ['created_at','actor','actor_role','action_type','entity_type','entity_id','old_status','new_status','amount','reason']
MONEY_FIELDS = ['total','paid','remaining','refunded','pending']


def create_app(config=None):
    app = Flask(__name__)
    secret = os.environ.get('SECRET_KEY')
    app.config.update(SECRET_KEY=secret, SESSION_COOKIE_HTTPONLY=True,
        SESSION_COOKIE_SAMESITE='Lax', SESSION_COOKIE_SECURE=os.environ.get('COOKIE_SECURE')=='1',
        SESSION_COOKIE_NAME='contour_sid', MAX_CONTENT_LENGTH=64*1024,
        PERMANENT_SESSION_LIFETIME=timedelta(hours=8),
        SESSION_STORE=os.environ.get('SESSION_STORE', str(Path('.runtime')/'sessions.sqlite3')))
    if config: app.config.update(config)
    if not app.config['SECRET_KEY'] or len(app.config['SECRET_KEY']) < 32:
        raise RuntimeError('Создайте .env через setup.ps1: SECRET_KEY должен содержать не менее 32 символов.')
    store = Store(app.config['SESSION_STORE'])

    def csrf():
        if 'csrf' not in session: session['csrf'] = secrets.token_urlsafe(32)
        return session['csrf']

    @app.before_request
    def load_context():
        g.user = store.get(session.get('sid'))
        if request.method == 'POST':
            value = request.form.get('_csrf','')
            expected = session.get('csrf','')
            if not expected or not hmac.compare_digest(value,expected): abort(400, description='Срок действия формы истёк. Обновите страницу и повторите действие.')
        if request.endpoint not in ('login','static','health',None) and not g.user:
            flash('Войдите в систему.','info')
            return redirect(url_for('login'))

    @app.after_request
    def secure_headers(response):
        response.headers['Cache-Control']='no-store'
        response.headers['X-Content-Type-Options']='nosniff'
        response.headers['X-Frame-Options']='DENY'
        response.headers['Referrer-Policy']='same-origin'
        response.headers['Content-Security-Policy']="default-src 'self'; style-src 'self'; script-src 'self'; img-src 'self' data:; form-action 'self'; frame-ancestors 'none'; base-uri 'self'"
        return response

    @app.context_processor
    def inject():
        return {'csrf':csrf, 'nav':NAV.get(g.user['role'],[]) if g.get('user') else [], 'role_labels':ROLE_LABELS, 'labels':LABELS, 'values':VALUES, 'now':datetime.now(db.TZ)}

    @app.template_filter('display')
    def display(v, key=''):
        if v is None or v=='': return '—'
        if isinstance(v,bool): return 'Да' if v else 'Нет'
        if isinstance(v,datetime): return v.astimezone(db.TZ).strftime('%d.%m.%Y %H:%M')
        if isinstance(v,date): return v.strftime('%d.%m.%Y')
        if key in MONEY:
            try: return f'{Decimal(v):,.2f}'.replace(',',' ').replace('.',',')+' ₽'
            except Exception: pass
        if isinstance(v,dict) or isinstance(v,list): return json.dumps(v,ensure_ascii=False,indent=2,default=str)
        if isinstance(v,str): return VALUES.get(v,v)
        return str(v)

    def allow(*roles):
        if not g.user or g.user['role'] not in roles: abort(403)
    def tx(): return db.transaction(g.user['role'],g.user)
    def safe_back(default='dashboard'):
        target=request.form.get('_back','') if request.method=='POST' else request.args.get('back','')
        if target and target.startswith('/') and not target.startswith('//') and '\\' not in target and not any(ord(c)<32 for c in target):
            p=urlsplit(target)
            if not p.scheme and not p.netloc: return target
        return url_for(default)
    def back_redirect(): return redirect(safe_back())
    def fail_or_not_found(row):
        if not row: abort(404)
        return row
    def resource(key):
        r=RESOURCES.get(key)
        if not r: abort(404)
        allow(r.role)
        return r
    def link(label, endpoint, tone='', **kw): return {'label':label,'url':url_for(endpoint,**kw),'tone':tone}
    def action(label, op, ident, back=None, tone='', **kw):
        return link(label,'operation',tone,op=op,ident=ident,back=back or request.full_path.rstrip('?'),**kw)
    def tab(rows, columns, actions=None, title=None, note=None, record=False):
        return {'rows':rows,'columns':columns,'actions':actions or {},'title':title,'note':note,'record':record}
    def query_arg(key='q',maxlen=160): return request.args.get(key,'').strip()[:maxlen]
    def search_value(): return '%'+query_arg()+'%'
    def positive(value, label): return parse(F(label,'int',label=label),str(value or ''))
    def list_page(title, subtitle, tables, buttons=None, filters=None, summary=None, eyebrow='Рабочая область'):
        return render_template('page.html',title=title,subtitle=subtitle,tables=tables,page_buttons=buttons or [],filters=filters or [],summary=summary or [],eyebrow=eyebrow)
    def form_page(title, subtitle, fields, values, back, confirm=None, submit='Сохранить', danger=False):
        return render_template('form.html',title=title,subtitle=subtitle,fields=fields,form_values=values,back=back,confirm=confirm,submit=submit,danger=danger)
    def prepare_fields(conn, fields, raw):
        result=[]
        for f in fields:
            opts=choices(conn,f)
            if f.options=='cities' and request.args.get('tour_context'):
                tour_id=positive(request.args['tour_context'],'Тур')
                opts=[(str(r['id']),r['label']) for r in db.rows(conn,"SELECT c.tour_city_id AS id,c.city_name||' · '||t.name AS label FROM tour_cities c JOIN tours t USING(tour_id) WHERE c.tour_id=%s ORDER BY c.visit_order",(tour_id,))]
                if len(opts)==1 and not raw.get(f.name): raw[f.name]=opts[0][0]
            result.append(dict(name=f.name,label=f.label or LABELS.get(f.name,f.name),kind=f.kind,required=f.required,maxlen=f.maxlen,options=opts,value=input_value(raw.get(f.name),f)))
        return result
    def simple_field(name,label,kind='text',required=True,options=None,value=''):
        return dict(name=name,label=label,kind=kind,required=required,maxlen=300,options=options or [],value=str(value) if value is not None else '')
    def filter_field(name,label,options=None,kind='text',value=None):
        return simple_field(name,label,'select' if options is not None else kind,False,options,request.args.get(name,'') if value is None else value)
    def options(values): return [(v,VALUES.get(v,v)) for v in values]
    def status_filter(allowed):
        value=query_arg('status')
        if value and value not in allowed: raise ValueError('Неизвестный статус.')
        return value

    @app.errorhandler(db.SessionInvalid)
    def expired(_):
        store.delete(session.get('sid')); session.clear()
        flash('Сессия истекла или ваш аккаунт изменён. Войдите снова.','error')
        return redirect(url_for('login'))
    @app.errorhandler(psycopg.Error)
    def sql_error(error):
        state=error.sqlstate or ''
        messages={'23502':'Заполните все обязательные поля.','23505':'Такая запись уже существует. Проверьте уникальные поля.','23503':'Операция запрещена: объект связан с другими записями или связанная запись не найдена.','23514':'Данные нарушают установленное ограничение. Проверьте даты, сумму или другие условия.','22P02':'Неверный формат данных.','22003':'Число выходит за допустимые пределы.','42501':'У вашей роли нет доступа к этой операции или этим данным.','57014':'Операция заняла слишком много времени. Повторите попытку.','40001':'Данные изменились параллельно. Повторите операцию.','40P01':'Возник конфликт параллельных операций. Повторите попытку.'}
        if state=='P0001': msg=error.diag.message_primary or 'Операция отклонена правилами ConTour.'
        elif state in messages: msg=messages[state]
        elif isinstance(error,psycopg.OperationalError): msg='Не удалось связаться с PostgreSQL. Проверьте контейнер, настройки и пароль технической роли.'
        else: msg='СУБД отклонила операцию. Обратитесь к администратору приложения.'
        # Never log SQL text, parameter values, tokens, passwords or database exception details.
        app.logger.warning('Database operation failed: SQLSTATE=%s endpoint=%s',state or 'connection',request.endpoint)
        if request.method=='POST' and request.endpoint!='login':
            flash(msg,'error'); return back_redirect()
        if request.endpoint=='login': return render_template('login.html',error=msg),503 if not state else 400
        return render_template('error.html',title='Операция недоступна',message=msg),503 if not state else (403 if state=='42501' else 400)
    @app.errorhandler(ValueError)
    def validation(error):
        message=str(error) or 'Проверьте введённые данные.'
        if request.method=='POST': flash(message,'error'); return back_redirect()
        return render_template('error.html',title='Проверьте параметры',message=message),400
    @app.errorhandler(400)
    @app.errorhandler(403)
    @app.errorhandler(404)
    def http_error(error):
        message={400:'Некорректный запрос или истёкшая форма.',403:'Вашей роли недоступен этот раздел или операция.',404:'Запись или страница не найдена.'}[error.code]
        if error.code==400 and error.description: message=error.description
        return render_template('error.html',title=f'Ошибка {error.code}',message=message),error.code
    @app.errorhandler(500)
    def internal_error(_):
        return render_template('error.html',title='Внутренняя ошибка',message='Не удалось завершить запрос. Проверьте настройки приложения и повторите попытку.'),500

    @app.get('/health')
    def health():
        try:
            with db.transaction('AUTH') as conn: db.one(conn,'SELECT 1 AS ok')
            return {'status':'ok'}
        except Exception: return {'status':'database_unavailable'},503

    @app.route('/login',methods=['GET','POST'])
    def login():
        if g.user: return redirect(url_for('dashboard'))
        if request.method=='GET': return render_template('login.html')
        username=request.form.get('username','').strip(); password=request.form.get('password','')
        if not username or not password or len(username)>100 or len(password)>256:
            return render_template('login.html',error='Введите корректные логин и пароль.'),400
        token=None
        with db.transaction('AUTH') as conn:
            account=db.one(conn,'SELECT * FROM public.get_auth_credentials(%s)',(username,))
            if not account or not account['is_active'] or account['role_code'] not in db.ROLES or not check_password_hash(account['password_hash'],password):
                return render_template('login.html',error='Неверный логин или пароль либо учётная запись заблокирована.'),401
            token=db.one(conn,'SELECT public.issue_session(%s,%s) AS token',(account['account_id'],account['password_hash']))['token']
        actor={'role':account['role_code'],'account_id':account['account_id'],'token':token}
        try:
            with db.transaction(actor['role'],actor) as conn: db.call(conn,'log_auth_event','LOGIN')
            sid=store.put(account,token)
        except Exception:
            try:
                with db.transaction('AUTH') as conn: db.one(conn,'SELECT public.revoke_session(%s)',(token,))
            except Exception: app.logger.warning('Failed to revoke incomplete login session')
            raise
        session.clear(); session['sid']=sid; session['csrf']=secrets.token_urlsafe(32); session.permanent=True
        flash('Вы успешно вошли в ConTour.','success')
        return redirect(url_for('dashboard'))

    @app.post('/logout')
    def logout():
        failed=False
        try:
            with tx() as conn: db.call(conn,'log_auth_event','LOGOUT')
        except (db.SessionInvalid,psycopg.Error): pass
        try:
            with db.transaction('AUTH') as conn: db.one(conn,'SELECT public.revoke_session(%s)',(g.user['token'],))
        except psycopg.Error: failed=True
        store.delete(session.get('sid')); session.clear()
        flash('Вы вышли из системы.' if not failed else 'Локальная сессия закрыта. Серверный токен истечёт автоматически; связь с БД недоступна.','info')
        return redirect(url_for('login'))

    @app.get('/')
    def dashboard():
        role=g.user['role']; cards=[]; tables=[]
        with tx() as conn:
            if role=='MANAGER':
                apps=db.function(conn,'get_new_applications'); tours=db.function(conn,'api_tour_catalog'); expired=db.function(conn,'get_overdue_for_staff')
                cards=[('Новые заявки',len(apps),'resource_list',{'key':'applications','status':'NEW'}),('Открытые туры',sum(t['status']=='OPEN' and t['start_at']>datetime.now(db.TZ) for t in tours),'tour_list',{'status':'OPEN'}),('Просрочки',len(expired),'overdue',{})]
                tables=[tab(apps[:8],['application_id','client_name','preferred_country','tourists_count','max_budget'],{i:[link('Открыть','application_detail',ident=r['application_id'])] for i,r in enumerate(apps[:8])},'Новые заявки')]
            elif role=='ACCOUNTANT':
                billing=db.function(conn,'get_billing_bookings'); pending=db.function(conn,'get_pending_refunds'); overdue_rows=db.function(conn,'get_overdue_for_staff')
                waiting=[r for r in billing if r['status'] in BOOKING_STATES[:3]]
                cards=[('Ожидают оплаты',len(waiting),'booking_list',{}),('Возвраты к выплате',len(pending),'refunds',{}),('Просрочки',len(overdue_rows),'overdue',{})]
                tables=[tab(waiting[:8],BILLING_COLUMNS,{i:[link('Карточка','booking_detail',ident=r['booking_id'])] for i,r in enumerate(waiting[:8])},'Брони, ожидающие оплаты')]
            elif role=='GUIDE':
                tours=db.function(conn,'get_guide_tours')
                cards=[('Назначено туров',len(tours),'tour_list',{}),('Предстоящие',sum(r['start_at']>datetime.now(db.TZ) and r['status']=='OPEN' for r in tours),'tour_list',{}),('В процессе',sum(r['status']=='IN_PROGRESS' for r in tours),'tour_list',{})]
                tables=[tab(tours,GUIDE_COLUMNS,{i:[link('Программа и группа','tour_detail',ident=r['tour_id'])] for i,r in enumerate(tours)},'Мои поездки')]
            else:
                tours=db.function(conn,'api_tour_catalog'); staff=db.function(conn,'get_staff_accounts')
                cards=[('Всего туров',len(tours),'tour_list',{}),('Черновики',sum(r['status']=='DRAFT' for r in tours),'tour_list',{'status':'DRAFT'}),('Сотрудники',len(staff),'resource_list',{'key':'employees'})]
                recent=sorted(tours,key=lambda r:r['start_at'],reverse=True)[:8]
                tables=[tab(recent,TOUR_COLUMNS,{i:[link('Управлять','tour_detail',ident=r['tour_id'])] for i,r in enumerate(recent)},'Каталог поездок')]
        summary=[{'label':a,'value':b,'url':url_for(c,**d)} for a,b,c,d in cards]
        return list_page('Рабочий стол','ConTour · '+ROLE_LABELS[role]+'. Данные загружены из PostgreSQL.',tables,summary=summary,eyebrow='Обзор')

    def application_rows(conn,status='',search=''):
        return db.rows(conn,"""SELECT a.*, concat_ws(' ',c.last_name,c.first_name,c.middle_name) AS client_name, coalesce(m.employee_name,'Сотрудник №'||a.manager_id) AS manager_name, public.api_application_status(a.application_id) AS status
            FROM applications a JOIN clients c USING(client_id) LEFT JOIN public.get_manager_directory() m ON m.employee_id=a.manager_id
            WHERE concat_ws(' ',a.application_id,c.last_name,c.first_name,c.middle_name,a.preferred_country,a.preferred_category) ILIKE %s AND (%s='' OR public.api_application_status(a.application_id)=%s) ORDER BY a.created_at DESC,a.application_id DESC""",('%'+search+'%',status,status))

    @app.get('/records/<key>')
    def resource_list(key):
        if key=='tours': return redirect(url_for('tour_list'))
        r=resource(key); q=query_arg(); parent_filter=None; filters=[filter_field('q','Поиск')]; buttons=[]
        with tx() as conn:
            if key=='applications':
                status=status_filter(['NEW','PROCESSED','CLOSED']); filters.append(filter_field('status','Статус',options(['NEW','PROCESSED','CLOSED'])))
                result=application_rows(conn,status,q)
            elif key=='accounts':
                result=db.rows(conn,"""SELECT a.account_id,a.employee_id,a.role_id,a.username,a.is_active,a.created_at,concat_ws(' ',e.last_name,e.first_name,e.middle_name) AS employee_name,r.code AS role_code FROM accounts a JOIN employees e USING(employee_id) JOIN roles r USING(role_id) WHERE concat_ws(' ',a.username,e.last_name,e.first_name,e.middle_name,r.name) ILIKE %s ORDER BY a.account_id""",(search_value(),))
            else:
                # Identifiers here come only from the fixed RESOURCES map.
                where=["concat_ws(' ',"+','.join(f'{c}::text' for c in r.search)+') ILIKE %s']; params=[search_value()]
                if r.parent and request.args.get(r.parent):
                    parent_filter=positive(request.args[r.parent],LABELS[r.parent]); where.append(f'{r.parent}=%s'); params.append(parent_filter)
                result=db.rows(conn,f'SELECT {", ".join(dict.fromkeys([*r.columns,*([r.parent] if r.parent else [])]))} FROM public.{key} WHERE '+ ' AND '.join(where)+f' ORDER BY {r.key} DESC',tuple(params))
            back=request.full_path.rstrip('?')
            buttons.append(link('＋ Добавить','resource_form',key=key,ident=0,back=back,**({r.parent:parent_filter} if parent_filter else {})))
            actions={}
            free_employees={employee['employee_id'] for employee in db.rows(conn,'SELECT e.employee_id FROM employees e LEFT JOIN accounts a USING(employee_id) WHERE a.account_id IS NULL')} if key=='employees' else set()
            for i,row in enumerate(result):
                ident=row[r.key]; a=[]
                if key=='applications': a.append(link('Открыть','application_detail',ident=ident))
                elif key=='clients': a.append(link('Карточка','client_detail',ident=ident))
                elif key=='employees' and ident in free_employees: a.append(link('Создать аккаунт','resource_form',key='accounts',ident=0,employee_id=ident,back=back))
                if key!='applications' or row['status']=='NEW': a.append(link('Изменить','resource_form',key=key,ident=ident,back=back))
                if key=='accounts':
                    a.extend([action('Сменить роль','change_account_role',ident),action('Блокировать' if row['is_active'] else 'Активировать','block_account' if row['is_active'] else 'activate_account',ident,tone='danger' if row['is_active'] else '')])
                if r.delete: a.append(action('Удалить','delete_'+key,ident,tone='danger'))
                actions[i]=a
            if key=='employees':
                staff=db.function(conn,'get_staff_accounts')
                extra=[tab(staff,['employee_name','role_name','username','is_active'],title='Справочник учётных записей')]
            else: extra=[]
        return list_page(r.title,'Поиск выполняется в PostgreSQL. Изменения проверяются серверными ограничениями.',[tab(result,r.columns,actions),*extra],buttons,filters)

    @app.route('/records/<key>/<int:ident>/edit',methods=['GET','POST'])
    def resource_form(key,ident):
        r=resource(key); editing=ident!=0
        default_back=url_for('tour_list') if key=='tours' else url_for('resource_list',key=key)
        # A local navigation target only; the database decides actual permissions.
        back=request.args.get('back') or default_back
        if not back.startswith('/') or back.startswith('//') or '\\' in back or any(ord(c)<32 for c in back): back=default_back
        fields=[f for f in r.fields if not(editing and f.immutable)]
        if editing and key=='accounts': fields=[replace(f,required=False) if f.name=='password' else f for f in fields]
        with tx() as conn:
            raw={}
            if editing:
                cols=[f.name for f in r.fields if f.name!='password']
                raw=fail_or_not_found(db.one(conn,f'SELECT {", ".join(cols)} FROM public.{key} WHERE {r.key}=%s',(ident,)))
            elif key=='applications': raw['manager_id']=g.user['employee_id']
            if not editing:
                for f in fields:
                    if f.kind=='select' and request.args.get(f.name): raw[f.name]=request.args[f.name]
            if request.method=='POST':
                payload={f.name:parse(f,request.form.get(f.name,'')) for f in fields}
                if key=='accounts':
                    pw=payload.pop('password',None)
                    if pw: payload['password_hash']=generate_password_hash(pw,method='scrypt')
                if editing:
                    sets=', '.join(f'{n}=%s'+('::public.tour_category' if n in ('category','preferred_category') else '') for n in payload)
                    row=db.one(conn,f'UPDATE public.{key} SET {sets} WHERE {r.key}=%s RETURNING {r.key}',(*payload.values(),ident))
                else:
                    slots=', '.join('%s'+('::public.tour_category' if n in ('category','preferred_category') else '') for n in payload)
                    row=db.one(conn,f'INSERT INTO public.{key} ({", ".join(payload)}) VALUES ({slots}) RETURNING {r.key}',tuple(payload.values()))
                fail_or_not_found(row); new_id=row[r.key]
            else:
                form_fields=prepare_fields(conn,fields,raw)
        if request.method=='POST':
            flash('Изменения сохранены.' if editing else 'Запись создана.','success')
            if key=='clients': return redirect(url_for('client_detail',ident=new_id))
            if key=='applications': return redirect(url_for('application_detail',ident=new_id))
            if key=='tours': return redirect(url_for('tour_detail',ident=new_id))
            return redirect(back)
        return form_page(('Редактирование' if editing else 'Создание')+' · '+r.singular,'Обязательные поля отмечены *. Время поездок и операций — московское (UTC+3).',form_fields,{},back,submit='Сохранить изменения' if editing else 'Создать запись')

    @app.get('/clients/<int:ident>')
    def client_detail(ident):
        allow('MANAGER')
        with tx() as conn:
            c=fail_or_not_found(db.one(conn,'SELECT * FROM clients WHERE client_id=%s',(ident,)))
            apps=db.rows(conn,'SELECT a.*,public.api_application_status(a.application_id) AS status FROM applications a WHERE client_id=%s ORDER BY application_id DESC',(ident,))
        return list_page(' '.join(str(c[k]) for k in ('last_name','first_name','middle_name') if c[k]),'Карточка клиента · №'+str(ident),[tab([c],['phone','email','created_at'],title='Контакты',record=True),tab(apps,['application_id','preferred_country','preferred_category','desired_start_date','desired_end_date','tourists_count','max_budget','status'],{i:[link('Открыть','application_detail',ident=a['application_id'])] for i,a in enumerate(apps)},'Заявки клиента')],[link('Изменить','resource_form',key='clients',ident=ident,back=request.path),link('＋ Новая заявка','resource_form',key='applications',ident=0,client_id=ident,back=request.path)])

    @app.get('/applications/<int:ident>')
    def application_detail(ident):
        allow('MANAGER')
        with tx() as conn:
            a=fail_or_not_found(db.one(conn,"""SELECT a.*,concat_ws(' ',c.last_name,c.first_name,c.middle_name) AS client_name,public.api_application_status(a.application_id) AS status,coalesce(m.employee_name,'Сотрудник №'||a.manager_id) AS manager_name FROM applications a JOIN clients c USING(client_id) LEFT JOIN public.get_manager_directory() m ON m.employee_id=a.manager_id WHERE application_id=%s""",(ident,)))
            matches=db.function(conn,'find_matching_tours',ident) if a['status']=='NEW' else []
            b=db.one(conn,'SELECT booking_id,status,tour_id FROM bookings WHERE application_id=%s',(ident,))
        buttons=[link('Клиент','client_detail',ident=a['client_id'])]; tables=[tab([a],['client_name','manager_name','status','preferred_country','preferred_category','desired_start_date','desired_end_date','tourists_count','max_budget'],title='Пожелания клиента',record=True)]
        if a['status']=='NEW':
            buttons.extend([link('Изменить','resource_form',key='applications',ident=ident,back=request.path),action('Оформить бронь','create_booking',ident),action('Закрыть без бронирования','close_application',ident,tone='danger')])
            tables.append(tab(matches,['tour_name','start_at','end_at','free_seats','total_price'],{i:[action('Забронировать','create_booking',ident,tour_id=t['tour_id'])] for i,t in enumerate(matches)},'Подходящие туры','Подбор выполняет find_matching_tours(): страна, категория, даты, бюджет и свободные места.'))
        if b: tables.append(tab([b],['booking_id','status','tour_id'],{0:[link('Открыть бронь','booking_detail',ident=b['booking_id'])]},'Бронирование'))
        return list_page(f'Заявка №{ident}',a['client_name'],tables,buttons)

    @app.get('/tours')
    def tour_list():
        allow('MANAGER','ADMIN','GUIDE'); role=g.user['role']; st=status_filter(TOUR_STATES); q=search_value(); cat=query_arg('category'); country=query_arg('country')
        d1=query_arg('start_date'); d2=query_arg('end_date')
        try:
            f=datetime.combine(date.fromisoformat(d1),datetime.min.time(),db.TZ) if d1 else None
            t=datetime.combine(date.fromisoformat(d2)+timedelta(days=1),datetime.min.time(),db.TZ) if d2 else None
            if f and t and f>=t: raise ValueError()
        except (ValueError,OverflowError): raise ValueError('Некорректный диапазон дат.') from None
        date_clause=' AND (%s::timestamptz IS NULL OR start_at >= %s::timestamptz) AND (%s::timestamptz IS NULL OR start_at < %s::timestamptz) '
        with tx() as conn:
            if role=='GUIDE':
                data=db.rows(conn,"SELECT * FROM public.get_guide_tours() WHERE tour_name ILIKE %s AND (%s='' OR status::text=%s)"+date_clause+" ORDER BY start_at",(q,st,st,f,f,t,t)); cols=GUIDE_COLUMNS
            else:
                if cat and cat not in CATEGORIES: raise ValueError('Неизвестная категория.')
                data=db.rows(conn,"SELECT * FROM public.api_tour_catalog() WHERE concat_ws(' ',tour_name,country) ILIKE %s AND (%s='' OR status::text=%s) AND (%s='' OR category::text=%s) AND (%s='' OR country ILIKE %s)"+date_clause+" ORDER BY start_at DESC",(q,st,st,cat,cat,country,'%'+country+'%',f,f,t,t)); cols=TOUR_COLUMNS
        buttons=[link('＋ Создать тур','resource_form',key='tours',ident=0)] if role=='ADMIN' else []
        filters=[filter_field('q','Название / страна' if role!='GUIDE' else 'Название'),filter_field('status','Статус',options(TOUR_STATES)),filter_field('start_date','Выезд с',kind='date'),filter_field('end_date','Выезд по',kind='date')]
        if role!='GUIDE': filters.extend([filter_field('country','Страна'),filter_field('category','Категория',options(CATEGORIES))])
        return list_page('Мои поездки' if role=='GUIDE' else 'Каталог туров','Программы, даты и состояние групп. Свободные места вычисляет PostgreSQL.',[tab(data,cols,{i:[link('Открыть','tour_detail',ident=t['tour_id'])] for i,t in enumerate(data)})],buttons,filters)

    @app.get('/tours/<int:ident>')
    def tour_detail(ident):
        allow('MANAGER','ADMIN','GUIDE'); role=g.user['role']; buttons=[]; tables=[]
        with tx() as conn:
            if role=='GUIDE':
                t=fail_or_not_found(db.one(conn,'SELECT * FROM public.get_guide_tours() WHERE tour_id=%s',(ident,)))
                tables.append(tab([t],GUIDE_COLUMNS,title='Поездка',record=True))
                tables.append(tab(db.function(conn,'get_tour_program',ident),PROGRAM_COLUMNS,title='Программа по дням'))
                tables.append(tab(db.function(conn,'get_guide_tourists',ident),['booking_id','tourist_name'],title='Список туристов',note='Только участники назначенного тура. Паспортные и финансовые сведения не раскрываются.'))
            else:
                t=fail_or_not_found(db.one(conn,'SELECT * FROM public.api_tour_catalog() WHERE tour_id=%s',(ident,)))
                desc=db.one(conn,'SELECT description FROM tours WHERE tour_id=%s',(ident,))
                tables.append(tab([{**t,**desc}],TOUR_COLUMNS+['description'],title='Параметры поездки',record=True))
                tables.append(tab(db.function(conn,'get_tour_program',ident),PROGRAM_COLUMNS,title='Программа по дням'))
                if role=='ADMIN':
                    read=db.function(conn,'api_tour_readiness',ident)
                    tables.append(tab(read,['has_route','has_guide','unpaid_bookings','incomplete_bookings'],title='Готовность к открытию и выезду',record=True))
                    upcoming=t['start_at']>datetime.now(db.TZ)
                    editable=t['status'] in ('DRAFT','OPEN') and upcoming
                    if t['status'] not in ('COMPLETED','CANCELLED'): buttons.append(link('Изменить параметры','resource_form',key='tours',ident=ident,back=request.path))
                    if t['status']=='DRAFT':
                        buttons.append(action('Удалить черновик','delete_tours',ident,tone='danger'))
                        if upcoming: buttons.append(action('Открыть продажи','open_tour',ident))
                    if t['status'] in ('DRAFT','OPEN') and upcoming: buttons.append(action('Отменить тур','cancel_tour',ident,tone='danger'))
                    if t['status']=='OPEN' and not upcoming: buttons.append(action('Тур не состоялся','cancel_unstarted_tour',ident,tone='danger'))
                    guides=db.rows(conn,"SELECT g.employee_id,concat_ws(' ',e.last_name,e.first_name,e.middle_name) AS employee_name,g.assigned_at FROM tour_guides g JOIN employees e USING(employee_id) WHERE g.tour_id=%s ORDER BY e.last_name",(ident,))
                    ga={i:[action('Снять назначение','unassign_guide',ident,employee_id=r['employee_id'],tone='danger')] for i,r in enumerate(guides)} if editable else {}
                    tables.append(tab(guides,['employee_name','assigned_at'],ga,'Назначенные гиды'))
                    if editable: buttons.append(action('＋ Назначить гида','assign_guide',ident))
                    for key in ('tour_cities','hotels','transfers','excursions'):
                        r=RESOURCES[key]
                        if r.parent=='tour_city_id':
                            data=db.rows(conn,f'SELECT x.*,c.city_name FROM public.{key} x JOIN tour_cities c USING(tour_city_id) WHERE c.tour_id=%s ORDER BY x.{r.key}',(ident,)); cols=('city_name',*r.columns)
                        else:
                            data=db.rows(conn,f'SELECT * FROM public.{key} WHERE tour_id=%s ORDER BY {r.key}',(ident,)); cols=r.columns
                        acts={i:[link('Изменить','resource_form',key=key,ident=x[r.key],back=request.path),action('Удалить','delete_'+key,x[r.key],tone='danger')] for i,x in enumerate(data)} if editable else {}
                        table=tab(data,cols,acts,r.title)
                        if editable:
                            table['buttons']=[link('＋ Добавить','resource_form',key=key,ident=0,back=request.path,**({'tour_id':ident} if r.parent=='tour_id' else {'tour_context':ident}))]
                        tables.append(table)
        return list_page(t['tour_name'],f'Тур №{ident} · '+VALUES.get(t['status'],t['status']),tables,buttons,eyebrow='Поездка')

    @app.get('/bookings')
    def booking_list():
        allow('MANAGER','ACCOUNTANT'); st=status_filter(BOOKING_STATES); role=g.user['role']
        with tx() as conn:
            if role=='MANAGER':
                data=db.rows(conn,"""SELECT b.*,concat_ws(' ',c.last_name,c.first_name,c.middle_name) AS client_name,t.name AS tour_name FROM bookings b JOIN applications a USING(application_id) JOIN clients c USING(client_id) JOIN tours t USING(tour_id) WHERE concat_ws(' ',b.booking_id,c.last_name,c.first_name,c.middle_name,t.name) ILIKE %s AND (%s='' OR b.status::text=%s) ORDER BY b.created_at DESC,b.booking_id DESC""",(search_value(),st,st)); cols=BOOKING_COLUMNS
            else:
                data=db.rows(conn,"SELECT * FROM public.get_billing_bookings() WHERE concat_ws(' ',booking_id,client_name,tour_name) ILIKE %s AND (%s='' OR status::text=%s) ORDER BY booking_id DESC",(search_value(),st,st)); cols=BILLING_COLUMNS
        return list_page('Бронирования','Состояния, сроки и суммы определяются серверной бизнес-логикой.',[tab(data,cols,{i:[link('Открыть','booking_detail',ident=b['booking_id'])] for i,b in enumerate(data)})],filters=[filter_field('q','Клиент, тур, номер'),filter_field('status','Статус',options(BOOKING_STATES))])

    @app.get('/bookings/<int:ident>')
    def booking_detail(ident):
        allow('MANAGER','ACCOUNTANT'); role=g.user['role']; buttons=[]; tables=[]
        with tx() as conn:
            if role=='MANAGER':
                b=fail_or_not_found(db.one(conn,"""SELECT b.*,concat_ws(' ',c.last_name,c.first_name,c.middle_name) AS client_name,t.name AS tour_name,t.start_at AS tour_start,t.status AS tour_status FROM bookings b JOIN applications a USING(application_id) JOIN clients c USING(client_id) JOIN tours t USING(tour_id) WHERE booking_id=%s""",(ident,)))
                tables.append(tab([b],['client_name','tour_name','tourists_count','agreed_unit_price','payment_mode','first_payment_deadline','final_payment_deadline','status'],title='Условия бронирования',record=True))
                buttons.append(link('Заявка','application_detail',ident=b['application_id']))
                tourists=db.rows(conn,'SELECT * FROM tourists WHERE booking_id=%s ORDER BY tourist_id',(ident,))
                editable=b['status'] in ACTIVE_BOOKINGS and b['tour_status']=='OPEN' and b['tour_start']>datetime.now(db.TZ)
                if editable:
                    buttons.append(action('Отменить по просьбе клиента','cancel_booking',ident,tone='danger'))
                    buttons.append(link('＋ Добавить туриста','resource_form',key='tourists',ident=0,booking_id=ident,back=request.path))
                ta={i:[link('Изменить','resource_form',key='tourists',ident=t['tourist_id'],back=request.path),action('Удалить','delete_tourists',t['tourist_id'],tone='danger')] for i,t in enumerate(tourists)} if editable else {}
                tables.append(tab(tourists,RESOURCES['tourists'].columns,ta,f'Туристы · {len(tourists)} из {b["tourists_count"]}'))
            else:
                b=fail_or_not_found(db.one(conn,'SELECT * FROM public.get_billing_bookings() WHERE booking_id=%s',(ident,)))
                tables.append(tab([b],['client_name','tour_name','status'],title='Бронирование',record=True))
                if b['status'] in BOOKING_STATES[:3]: buttons.append(action('＋ Зарегистрировать оплату','register_payment',ident))
                payments=db.function(conn,'get_booking_payments',ident)
                tables.append(tab(payments,['payment_id','operation_type','amount','created_at','confirmed_at'],{i:[action('Подтвердить выплату','confirm_refund',p['payment_id'])] for i,p in enumerate(payments) if p['operation_type']=='REFUND' and p['confirmed_at'] is None},'Финансовые операции'))
            fin=fail_or_not_found(db.one(conn,'SELECT * FROM public.get_booking_finance(%s)',(ident,)))
            tables.insert(1,tab([fin],MONEY_FIELDS,title='Финансовое состояние',note='Используется согласованная цена брони, а не текущая цена тура. Остаток по отменённой брони носит справочный характер и не подлежит оплате.',record=True))
            history=db.function(conn,'get_booking_history',ident)
            tables.append(tab(history,HISTORY_COLUMNS,title='История бронирования',note='Записи создаются триггерами и не редактируются.'))
        return list_page(f'Бронирование №{ident}',b['tour_name']+' · '+VALUES.get(b['status'],b['status']),tables,buttons)

    @app.get('/refunds')
    def refunds():
        allow('ACCOUNTANT')
        with tx() as conn: data=db.rows(conn,"SELECT * FROM public.get_pending_refunds() WHERE concat_ws(' ',booking_id,client_name,tour_name) ILIKE %s ORDER BY created_at",(search_value(),))
        return list_page('Возвраты к выплате','Система рассчитывает возврат при отмене. Бухгалтер подтверждает только факт выплаты.',[tab(data,['payment_id','booking_id','client_name','tour_name','amount','created_at'],{i:[action('Подтвердить выплату','confirm_refund',r['payment_id']),link('Бронь','booking_detail',ident=r['booking_id'])] for i,r in enumerate(data)})],filters=[filter_field('q','Поиск')])

    @app.get('/overdue')
    def overdue():
        allow('MANAGER','ACCOUNTANT')
        with tx() as conn: data=db.function(conn,'get_overdue_for_staff')
        return list_page('Просроченные бронирования','Отмена выполняется фоновым системным обработчиком. Обновите страницу после его запуска.',[tab(data,['booking_id','status','deadline'],{i:[link('Бронь','booking_detail',ident=r['booking_id'])] for i,r in enumerate(data)})],buttons=[link('Отменённые по неоплате','booking_list',status='CANCELLED_NONPAYMENT')])

    def period():
        today=datetime.now(db.TZ).date()
        start=request.args.get('from',(today-timedelta(days=180)).isoformat()); end=request.args.get('to',(today+timedelta(days=365)).isoformat())
        try:
            f=date.fromisoformat(start); t=date.fromisoformat(end)
            if f>t: raise ValueError()
            return start,end,datetime.combine(f,datetime.min.time(),db.TZ),datetime.combine(t+timedelta(days=1),datetime.min.time(),db.TZ)
        except (ValueError,OverflowError): raise ValueError('Выберите корректный диапазон дат.') from None
    @app.get('/reports')
    def reports():
        allow('MANAGER','ACCOUNTANT','ADMIN'); allowed=REPORT_ACCESS[g.user['role']]; selected=request.args.get('report',allowed[0]);
        if selected not in allowed: abort(403)
        title,name,cols,note=REPORTS[selected]; start,end,f,t=period()
        with tx() as conn: data=db.function(conn,name,f,t)
        filters=[filter_field('report','Отчёт',[(x,REPORTS[x][0]) for x in allowed],value=selected),filter_field('from','С даты',kind='date',value=start),filter_field('to','По дату включительно',kind='date',value=end)]
        return list_page('Отчёты',title,[tab(data,cols,title=title,note=note)],filters=filters)
    @app.get('/audit')
    def audit():
        allow('ADMIN'); start,end,f,t=period(); role=query_arg('role'); entity=query_arg('entity'); booking=query_arg('booking')
        if role and role not in (*db.ROLES,'SYSTEM'): raise ValueError('Неизвестная роль.')
        action_type=query_arg('action')
        if action_type and action_type not in ('INSERT','UPDATE','DELETE','LOGIN','LOGOUT'): raise ValueError('Неизвестное действие.')
        booking_id=positive(booking,'Бронирование') if booking else None
        entities=['Booking','Payment','Tourist','Tour','Client','Application','Account','Employee','TourCity','Hotel','Transfer','Excursion','TourGuide','Role']
        if entity and entity not in entities: raise ValueError('Неизвестный тип объекта.')
        with tx() as conn:
            data=db.rows(conn,"""SELECT l.*,coalesce(nullif(concat_ws(' ',e.last_name,e.first_name,e.middle_name),''),'Система') AS actor FROM public.get_audit_log(%s,%s,%s,%s,%s) l LEFT JOIN accounts a ON a.account_id=l.actor_account_id LEFT JOIN employees e ON e.employee_id=a.employee_id WHERE (%s<>'SYSTEM' OR l.actor_account_id IS NULL) AND (%s='' OR l.action_type=%s) AND concat_ws(' ',e.last_name,e.first_name,l.entity_id,l.reason) ILIKE %s ORDER BY l.created_at DESC,l.audit_id DESC""",(f,t,role if role in db.ROLES else None,entity or None,booking_id,role,action_type,action_type,search_value()))
        for event in data:
            old=event['old_data'] or {}; new=event['new_data'] or {}; snapshot=new or old
            if event['entity_type']=='Payment':
                event['event_summary']=('Подтверждена выплата' if event['action_type']=='UPDATE' and new.get('confirmed_at') and not old.get('confirmed_at') else VALUES.get(snapshot.get('operation_type'), 'Финансовая операция'))+' · бронь №'+str(snapshot.get('booking_id','—'))+' · '+display(snapshot.get('amount'),'amount')
            elif event['entity_type']=='Booking' and old.get('status')!=new.get('status'):
                event['event_summary']=display(old.get('status'))+' → '+display(new.get('status'))
            else: event['event_summary']=VALUES.get(event['action_type'],event['action_type'])+' · '+VALUES.get(event['entity_type'],event['entity_type'])
        return list_page('Журнал действий','Неизменяемый журнал. Системные события отмечаются исполнителем «Система».',[tab(data,['audit_id','created_at','actor','actor_role','action_type','entity_type','entity_id','event_summary','reason','old_data','new_data'])],filters=[filter_field('from','С даты',kind='date',value=start),filter_field('to','По дату включительно',kind='date',value=end),filter_field('role','Роль',options((*db.ROLES,'SYSTEM'))),filter_field('entity','Объект',options(entities)),filter_field('action','Действие',options(['INSERT','UPDATE','DELETE','LOGIN','LOGOUT'])),filter_field('booking','Номер брони',kind='int'),filter_field('q','Исполнитель / причина')])

    OPS={
        'create_booking':('MANAGER','Создание бронирования','Сроки оплаты, цена и начальный статус будут определены автоматически.',None),
        'close_application':('MANAGER','Закрытие заявки','Заявка без брони будет закрыта.','Подтверждаю закрытие заявки.'),
        'cancel_booking':('MANAGER','Отмена бронирования','Система освободит места и рассчитает возврат по регламенту.','Подтверждаю отказ клиента от поездки.'),
        'register_payment':('ACCOUNTANT','Регистрация оплаты','Укажите фактически поступившую сумму. Тип платежа и статус вычислит БД.',None),
        'confirm_refund':('ACCOUNTANT','Подтверждение возврата','Сумма уже рассчитана системой. Это не создание нового платежа.','Подтверждаю фактическую выплату денежных средств.'),
        'open_tour':('ADMIN','Открытие продаж','База проверит маршрут и наличие гида.',None),
        'cancel_tour':('ADMIN','Отмена тура','Все активные брони будут отменены; оплаченные суммы подлежат полному возврату.','Подтверждаю отмену поездки агентством.'),
        'cancel_unstarted_tour':('ADMIN','Отмена несостоявшегося тура','Система рассчитает возвраты. Не используйте для фактически начавшейся поездки.','Подтверждаю, что поездка фактически не состоялась.'),
        'assign_guide':('ADMIN','Назначение гида','База проверяет роль, активность и пересечение назначений.',None),
        'unassign_guide':('ADMIN','Снятие назначения','Последнего гида открытого тура снять нельзя.','Подтверждаю снятие назначения.'),
        'block_account':('ADMIN','Блокировка аккаунта','Активные сессии будут отозваны. История сохранится.','Подтверждаю блокировку сотрудника.'),
        'activate_account':('ADMIN','Активация аккаунта','Сотрудник снова сможет входить в систему.','Подтверждаю активацию.'),
        'change_account_role':('ADMIN','Изменение роли','База проверит действующие назначения и заявки. Старые сессии будут отозваны.','Подтверждаю изменение полномочий.'),
    }
    for key,r in RESOURCES.items():
        if r.delete: OPS['delete_'+key]=(r.role,'Удаление · '+r.singular,'Запись будет удалена только при соблюдении бизнес-правил и ссылочной целостности.','Подтверждаю удаление выбранной записи.')

    @app.route('/operations/<op>/<int:ident>',methods=['GET','POST'])
    def operation(op,ident):
        spec=OPS.get(op)
        if not spec: abort(404)
        role,title,note,confirm=spec; allow(role)
        default=url_for('dashboard'); back=request.args.get('back',default)
        if not back.startswith('/') or back.startswith('//') or '\\' in back or any(ord(c)<32 for c in back): back=default
        fields=[]; args=[ident]; dest=back; detail=''; dangerous=op.startswith(('delete_','cancel_','block_','unassign_'))
        with tx() as conn:
            if op=='create_booking':
                a=fail_or_not_found(db.one(conn,"SELECT a.*,public.api_application_status(a.application_id) AS status FROM applications a WHERE application_id=%s",(ident,)))
                matches=db.function(conn,'find_matching_tours',ident); recommended={x['tour_id'] for x in matches}
                catalog=db.rows(conn,"SELECT * FROM public.api_tour_catalog() WHERE status='OPEN' AND start_at>now() ORDER BY start_at")
                opts=[(str(x['tour_id']),('Подходит · ' if x['tour_id'] in recommended else '')+x['tour_name']+' · '+display(x['start_at'])+f" · мест: {x['free_seats']}") for x in catalog]
                opts.sort(key=lambda x:int(x[0]) not in recommended)
                fields=[simple_field('tour_id','Выбранный тур','select',options=opts,value=request.args.get('tour_id','')),simple_field('count','Число туристов','int',value=a['tourists_count'])]; detail=f'Заявка №{ident} · '+VALUES.get(a['status'],a['status'])
                if request.method=='POST': args.extend([positive(request.form.get('tour_id'),'Тур'),positive(request.form.get('count'),'Число туристов'),None])
            elif op=='register_payment':
                b=fail_or_not_found(db.one(conn,'SELECT * FROM public.get_billing_bookings() WHERE booking_id=%s',(ident,)))
                detail=f'Бронь №{ident} · {b["client_name"]} · Остаток: {display(b["remaining"],"remaining")}'
                fields=[simple_field('amount','Фактически поступившая сумма, ₽','money',value='')]
                if request.method=='POST': args.extend([parse(F('amount','money'),request.form.get('amount','')),None])
                dest=url_for('booking_detail',ident=ident)
            elif op=='assign_guide':
                t=fail_or_not_found(db.one(conn,'SELECT name,start_at,end_at FROM tours WHERE tour_id=%s',(ident,)))
                guides=db.rows(conn,"""SELECT e.employee_id,concat_ws(' ',e.last_name,e.first_name,e.middle_name) AS employee_name,public.api_guide_conflict(e.employee_id,%s,%s,%s) AS conflict FROM employees e JOIN accounts a USING(employee_id) JOIN roles r USING(role_id) WHERE a.is_active AND r.code='GUIDE' AND NOT EXISTS(SELECT 1 FROM tour_guides g WHERE g.tour_id=%s AND g.employee_id=e.employee_id) ORDER BY e.last_name""",(ident,t['start_at'],t['end_at'],ident))
                fields=[simple_field('employee_id','Гид','select',options=[(str(x['employee_id']),x['employee_name']+(' · пересечение' if x['conflict'] else ' · свободен')) for x in guides])]; detail=t['name']
                if request.method=='POST': args.append(positive(request.form.get('employee_id'),'Гид'))
            elif op=='unassign_guide':
                e=positive(request.args.get('employee_id'),'Гид'); args.append(e)
                guide=fail_or_not_found(db.one(conn,"SELECT concat_ws(' ',e.last_name,e.first_name,e.middle_name) AS employee_name,t.name FROM tour_guides g JOIN employees e USING(employee_id) JOIN tours t USING(tour_id) WHERE g.tour_id=%s AND g.employee_id=%s",(ident,e))); detail=guide['employee_name']+' · '+guide['name']
            elif op=='change_account_role':
                a=fail_or_not_found(db.one(conn,'SELECT a.username,r.code FROM accounts a JOIN roles r USING(role_id) WHERE account_id=%s',(ident,))); detail=a['username']+' · '+VALUES.get(a['code'],a['code'])
                fields=[simple_field('role_code','Новая роль','select',options=options([r for r in db.ROLES if r!=a['code']]))]
                if request.method=='POST': args.append(parse(F('role_code','enum',options=db.ROLES),request.form.get('role_code','')))
            elif op=='confirm_refund':
                pending=fail_or_not_found(db.one(conn,'SELECT * FROM public.get_pending_refunds() WHERE payment_id=%s',(ident,))); detail=f'Бронь №{pending["booking_id"]} · {pending["client_name"]} · {display(pending["amount"],"amount")}'
            elif op=='cancel_booking':
                b=fail_or_not_found(db.one(conn,'SELECT booking_id,status FROM bookings WHERE booking_id=%s',(ident,))); detail=f'Бронирование №{ident} · '+VALUES.get(b['status'],b['status'])
            elif op in ('open_tour','cancel_tour','cancel_unstarted_tour'):
                t=fail_or_not_found(db.one(conn,'SELECT name,status FROM tours WHERE tour_id=%s',(ident,))); detail=t['name']+' · '+VALUES.get(t['status'],t['status'])
                if op=='cancel_unstarted_tour': args.append(True)
            elif op in ('block_account','activate_account'):
                a=fail_or_not_found(db.one(conn,'SELECT username,is_active FROM accounts WHERE account_id=%s',(ident,))); detail=a['username']+' · '+('Активен' if a['is_active'] else 'Заблокирован')
            elif op=='close_application': detail=f'Заявка №{ident}'
            elif op.startswith('delete_'):
                key=op[7:]; r=resource(key)
                cols=[x.name for x in r.fields if x.name in ('name','last_name','first_name','city_name','transport_type')]
                row=fail_or_not_found(db.one(conn,f'SELECT {r.key}'+(' ,'+','.join(cols) if cols else '')+f' FROM public.{key} WHERE {r.key}=%s',(ident,)))
                detail=r.singular+' №'+str(ident)+' · '+' '.join(str(row[c]) for c in cols if row[c])
            if request.method=='POST':
                if confirm and request.form.get('confirm')!='yes': raise ValueError('Необходимо явно подтвердить операцию.')
                if op.startswith('delete_'):
                    row=db.one(conn,f'DELETE FROM public.{key} WHERE {r.key}=%s RETURNING {r.key}',(ident,)); fail_or_not_found(row)
                    if key=='tours': dest=url_for('tour_list')
                else:
                    out=db.call(conn,op,*args)
                    if op=='create_booking': dest=url_for('booking_detail',ident=out['p_booking_id'])
        if request.method=='POST':
            flash('Операция успешно выполнена. Данные обновлены.','success'); return redirect(dest)
        return form_page(title,note+' '+detail,fields,{},back,confirm=confirm,submit='Выполнить операцию',danger=dangerous)

    return app
