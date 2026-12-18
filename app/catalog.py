"""Explicit form/SQL allowlists matching PR9's column-level GRANTs."""
from dataclasses import dataclass
from datetime import date, datetime
from decimal import Decimal, InvalidOperation
from .db import TZ, rows

ROLE_LABELS = {'MANAGER':'Менеджер','ACCOUNTANT':'Бухгалтер','GUIDE':'Гид','ADMIN':'Администратор','AUTH':'Авторизация','SYSTEM':'Система'}
VALUES = {**ROLE_LABELS,
 'BEACH':'Пляжный','MOUNTAIN':'Горный','EXCURSION':'Экскурсионный','COMBINED':'Комбинированный',
 'DRAFT':'Черновик','OPEN':'Открыт','IN_PROGRESS':'В процессе','COMPLETED':'Завершено','CANCELLED':'Отменён',
 'WAITING_PREPAYMENT':'Ожидает предоплаты','WAITING_FULL_PAYMENT':'Ожидает полной оплаты','WAITING_BALANCE':'Ожидает доплаты','PAID':'Оплачено',
 'CANCELLED_CLIENT':'Отменено клиентом','CANCELLED_NONPAYMENT':'Отменено по неоплате','CANCELLED_AGENCY':'Отменено агентством',
 'STANDARD':'Стандартная оплата','FULL':'Полная оплата','NEW':'Новая','PROCESSED':'Обработана','CLOSED':'Закрыта',
 'PREPAYMENT':'Предоплата','FULL_PAYMENT':'Полная оплата','BALANCE_PAYMENT':'Доплата','REFUND':'Возврат',
 'INSERT':'Создание','UPDATE':'Изменение','DELETE':'Удаление','LOGIN':'Вход','LOGOUT':'Выход',
 'Booking':'Бронирование','Payment':'Платёж','Tourist':'Турист','Tour':'Тур','Client':'Клиент','Application':'Заявка','Account':'Аккаунт','Employee':'Сотрудник','TourCity':'Город','Hotel':'Отель','Transfer':'Трансфер','Excursion':'Экскурсия','TourGuide':'Назначение гида','Role':'Роль',
 'HOTEL':'Отель','TRANSFER':'Трансфер','EXCURSION':'Экскурсия','CHECK_IN':'Заселение','CHECK_OUT':'Выселение'}
CATEGORIES = ['BEACH','MOUNTAIN','EXCURSION','COMBINED']
BOOKING_STATES = ['WAITING_PREPAYMENT','WAITING_FULL_PAYMENT','WAITING_BALANCE','PAID','COMPLETED','CANCELLED_CLIENT','CANCELLED_NONPAYMENT','CANCELLED_AGENCY']
TOUR_STATES = ['DRAFT','OPEN','IN_PROGRESS','COMPLETED','CANCELLED']
ACTIVE_BOOKINGS = BOOKING_STATES[:4]
LABELS = {'client_id':'Клиент','manager_id':'Менеджер','employee_id':'Сотрудник','account_id':'Аккаунт','role_id':'Роль','role_code':'Роль','role_name':'Роль','username':'Логин','is_active':'Активен','last_name':'Фамилия','first_name':'Имя','middle_name':'Отчество','phone':'Телефон','email':'Эл. почта','created_at':'Создано','name':'Название','country':'Страна','category':'Категория','start_at':'Начало','end_at':'Окончание','capacity':'Вместимость','price_per_person':'Цена за человека','description':'Описание','status':'Статус','tour_id':'Тур','tour_name':'Тур','tour_city_id':'Город маршрута','city_name':'Город','visit_order':'Порядок посещения','address':'Адрес','check_in_date':'Заселение','check_out_date':'Выселение','transport_type':'Транспорт','departure_point':'Откуда','arrival_point':'Куда','departure_at':'Отправление','arrival_at':'Прибытие','meeting_point':'Место встречи','application_id':'Заявка','preferred_country':'Желаемая страна','preferred_category':'Категория','desired_start_date':'Дата от','desired_end_date':'Дата до','tourists_count':'Туристов','max_budget':'Бюджет','closed_at':'Закрыто','booking_id':'Бронь','agreed_unit_price':'Согласованная цена','payment_mode':'Режим оплаты','first_payment_deadline':'Срок первого взноса','final_payment_deadline':'Срок полной оплаты','tourist_id':'Турист','birth_date':'Дата рождения','passport_country':'Страна выдачи паспорта','passport_series':'Серия паспорта','passport_number':'Номер паспорта','passport_issue_date':'Дата выдачи','passport_expiry_date':'Действителен до','client_name':'Клиент','manager_name':'Менеджер','employee_name':'Сотрудник','tourist_name':'Турист','free_seats':'Свободно','occupied':'Занято','total_price':'Стоимость','total':'Стоимость','paid':'Оплачено','remaining':'Остаток','refunded':'Возвращено','pending':'К возврату','payment_id':'Операция','operation_type':'Тип операции','amount':'Сумма','confirmed_at':'Подтверждено','deadline':'Срок','day_no':'День','event_at':'Время','event_type':'Событие','detail':'Подробности','audit_id':'Событие №','actor':'Исполнитель','actor_account_id':'Аккаунт исполнителя','actor_role':'Роль','action_type':'Действие','entity_type':'Объект','entity_id':'Номер объекта','old_status':'Было','new_status':'Стало','old_data':'До изменения','new_data':'После изменения','reason':'Причина','receipts':'Поступления','refunds_paid':'Выплачено возвратов','net_receipts':'Чистые поступления','refunds_pending':'Ожидают выплаты','cause':'Причина','booking_count':'Броней','released_seats':'Освобождено мест','applications_count':'Заявок','booked_count':'Броней','conversion_pct':'Конверсия, %','occupancy_pct':'Заполненность, %','has_route':'Есть маршрут','has_guide':'Есть гид','unpaid_bookings':'Неоплаченные брони','incomplete_bookings':'Неполные списки','assigned_at':'Назначен','conflict':'Пересечение','full_name':'ФИО','password':'Пароль','event_summary':'Содержание события'}
MONEY = frozenset('price_per_person agreed_unit_price max_budget total_price total paid remaining refunded pending amount receipts refunds_paid net_receipts refunds_pending'.split())

@dataclass(frozen=True)
class Field:
    name: str
    kind: str = 'text'
    required: bool = True
    options: object = None
    immutable: bool = False
    label: str | None = None
    maxlen: int = 300

def F(name,kind='text',required=True,options=None,immutable=False,label=None,maxlen=300):
    return Field(name,kind,required,options,immutable,label,maxlen)

PERSON = (F('last_name',maxlen=100),F('first_name',maxlen=100),F('middle_name',required=False,maxlen=100))
CONTACTS = (F('phone','tel',maxlen=32),F('email','email',False,maxlen=254))
@dataclass(frozen=True)
class Resource:
    title: str
    singular: str
    role: str
    key: str
    fields: tuple
    columns: tuple
    search: tuple
    delete: bool = False
    parent: str | None = None

RESOURCES = {
 'clients': Resource('Клиенты','Клиент','MANAGER','client_id',PERSON+CONTACTS,('client_id','last_name','first_name','middle_name','phone','email'),('last_name','first_name','middle_name','phone','email')),
 'applications': Resource('Заявки','Заявка','MANAGER','application_id',(F('client_id','select',options='clients',immutable=True),F('manager_id','select',options='managers'),F('preferred_country',required=False,maxlen=100),F('preferred_category','enum',False,CATEGORIES),F('desired_start_date','date'),F('desired_end_date','date'),F('tourists_count','int'),F('max_budget','money')),('application_id','client_name','manager_name','preferred_country','preferred_category','desired_start_date','desired_end_date','tourists_count','max_budget','status'),('preferred_country',)),
 'tours': Resource('Туры','Тур','ADMIN','tour_id',(F('name',maxlen=200),F('country',maxlen=100),F('category','enum',options=CATEGORIES),F('start_at','datetime'),F('end_at','datetime'),F('capacity','int'),F('price_per_person','money'),F('description','textarea',False,maxlen=5000)),('tour_id','tour_name','country','category','start_at','end_at','price_per_person','capacity','free_seats','status'),('name','country'),True),
 'tour_cities': Resource('Города маршрута','Город','ADMIN','tour_city_id',(F('tour_id','select',options='tours',immutable=True),F('city_name',maxlen=100),F('visit_order','int')),('tour_city_id','city_name','visit_order'),('city_name',),True,'tour_id'),
 'hotels': Resource('Отели','Отель','ADMIN','hotel_id',(F('tour_city_id','select',options='cities',immutable=True),F('name',maxlen=200),F('address'),F('check_in_date','date'),F('check_out_date','date'),F('description','textarea',False,maxlen=5000)),('hotel_id','name','address','check_in_date','check_out_date'),('name','address'),True,'tour_city_id'),
 'transfers': Resource('Трансферы','Трансфер','ADMIN','transfer_id',(F('tour_id','select',options='tours',immutable=True),F('transport_type',maxlen=100),F('departure_point'),F('arrival_point'),F('departure_at','datetime'),F('arrival_at','datetime'),F('description','textarea',False,maxlen=5000)),('transfer_id','transport_type','departure_point','arrival_point','departure_at','arrival_at'),('transport_type','departure_point','arrival_point'),True,'tour_id'),
 'excursions': Resource('Экскурсии','Экскурсия','ADMIN','excursion_id',(F('tour_city_id','select',options='cities',immutable=True),F('name',maxlen=200),F('start_at','datetime'),F('end_at','datetime'),F('meeting_point',required=False),F('description','textarea',False,maxlen=5000)),('excursion_id','name','start_at','end_at','meeting_point'),('name','meeting_point'),True,'tour_city_id'),
 'tourists': Resource('Туристы','Турист','MANAGER','tourist_id',(F('booking_id','select',options='bookings',immutable=True),)+PERSON+(F('birth_date','date'),F('passport_country',maxlen=100),F('passport_series',required=False,maxlen=30),F('passport_number',maxlen=40),F('passport_issue_date','date'),F('passport_expiry_date','date',False)),('tourist_id','last_name','first_name','middle_name','birth_date','passport_country','passport_number'),('last_name','first_name','middle_name'),True,'booking_id'),
 'employees': Resource('Сотрудники','Сотрудник','ADMIN','employee_id',PERSON+(F('phone','tel',False,maxlen=32),F('email','email',False,maxlen=254)),('employee_id','last_name','first_name','middle_name','phone','email'),('last_name','first_name','middle_name','phone','email')),
 'accounts': Resource('Учётные записи','Учётная запись','ADMIN','account_id',(F('employee_id','select',options='employees_free',immutable=True),F('role_id','select',options='roles',immutable=True),F('username',maxlen=100),F('password','password',True,maxlen=256)),('account_id','username','employee_name','role_code','is_active','created_at'),('username',)),
}

CHOICE_SQL = {
 'clients': "SELECT client_id AS id, concat_ws(' ',last_name,first_name,middle_name)||' · '||phone AS label FROM clients ORDER BY last_name,first_name",
 'managers':'SELECT employee_id AS id,employee_name AS label FROM public.get_manager_directory()',
 'tours':"SELECT tour_id AS id,name||' · '||to_char(start_at,'DD.MM.YYYY') AS label FROM tours WHERE status IN ('DRAFT','OPEN') ORDER BY start_at,name",
 'cities':"SELECT c.tour_city_id AS id,c.city_name||' · '||t.name||' ('||to_char(t.start_at,'DD.MM.YYYY')||')' AS label FROM tour_cities c JOIN tours t USING(tour_id) WHERE t.status IN ('DRAFT','OPEN') ORDER BY t.start_at,c.visit_order",
 'bookings':"SELECT b.booking_id AS id,'Бронь №'||b.booking_id||' · '||concat_ws(' ',c.last_name,c.first_name)||' · '||t.name AS label FROM bookings b JOIN applications a USING(application_id) JOIN clients c USING(client_id) JOIN tours t USING(tour_id) WHERE b.status IN ('WAITING_PREPAYMENT','WAITING_FULL_PAYMENT','WAITING_BALANCE','PAID') AND t.status='OPEN' AND t.start_at>now() ORDER BY b.booking_id DESC",
 'employees_free':"SELECT e.employee_id AS id,concat_ws(' ',e.last_name,e.first_name,e.middle_name) AS label FROM employees e LEFT JOIN accounts a USING(employee_id) WHERE a.account_id IS NULL ORDER BY e.last_name,e.first_name",
 'roles':'SELECT role_id AS id,name AS label FROM roles ORDER BY role_id',
}

def choices(conn, field):
    if field.kind == 'enum': return [(v,VALUES.get(v,v)) for v in field.options]
    if field.kind == 'select': return [(str(r['id']),r['label']) for r in rows(conn,CHOICE_SQL[field.options])]
    return []

def input_value(value, field):
    if value is None: return ''
    if field.kind == 'datetime' and isinstance(value,datetime): return value.astimezone(TZ).strftime('%Y-%m-%dT%H:%M')
    if isinstance(value,date): return value.isoformat()
    return str(value)

def parse(field, raw):
    raw = raw if field.kind=='password' else raw.strip()
    name = field.label or LABELS.get(field.name,field.name)
    if not raw:
        if field.required: raise ValueError(f'Заполните поле «{name}».')
        return None
    try:
        if field.kind in ('int','select'):
            value = int(raw)
            if not 0 < value <= 2147483647: raise ValueError()
            return value
        if field.kind == 'money':
            v=Decimal(raw.replace(',','.'))
            if not v.is_finite() or not 0 < v <= Decimal('9999999999.99') or v != v.quantize(Decimal('.01')): raise ValueError()
            return v
        if field.kind == 'date': return date.fromisoformat(raw)
        if field.kind == 'datetime':
            v=datetime.fromisoformat(raw)
            if v.tzinfo is not None: raise ValueError()
            return v.replace(tzinfo=TZ)
        if field.kind == 'enum':
            if raw not in field.options: raise ValueError()
            return raw
        if len(raw)>field.maxlen or '\x00' in raw: raise ValueError()
        if field.kind=='email' and ('@' not in raw or '.' not in raw.split('@')[-1] or any(c.isspace() for c in raw)): raise ValueError()
        if field.kind=='password' and len(raw)<8: raise ValueError()
        return raw
    except (ValueError,InvalidOperation,OverflowError):
        raise ValueError(f'Проверьте значение поля «{name}».') from None
