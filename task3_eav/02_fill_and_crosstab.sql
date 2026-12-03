-- Заполнение атрибутов и представление через CROSSTAB (расширение tablefunc).
CREATE EXTENSION IF NOT EXISTS tablefunc;

CALL eav_add_attribute('email',       'text',    'Электронная почта');
CALL eav_add_attribute('city',        'text',    'Город подключения');
CALL eav_add_attribute('device',      'text',    'Модель телефона');
CALL eav_add_attribute('credit_limit','numeric', 'Кредитный лимит, руб.');
CALL eav_add_attribute('contract_date','date',   'Дата заключения договора');
CALL eav_add_attribute('is_vip',      'bool',    'VIP-статус');

-- значения для первых 2000 абонентов (разный набор атрибутов у разных абонентов — суть EAV)
DO $$
DECLARE
    r record;
    cities text[] := ARRAY['Москва','Санкт-Петербург','Казань','Новосибирск','Екатеринбург'];
    devices text[] := ARRAY['iPhone 15','Samsung S24','Xiaomi 14','Pixel 8','Huawei P60'];
BEGIN
    FOR r IN SELECT cust_id, cname, dob FROM cust ORDER BY cust_id LIMIT 2000 LOOP
        CALL eav_set_value(r.cust_id, 'email', lower(r.cname) || r.cust_id || '@mail.ru');
        CALL eav_set_value(r.cust_id, 'city', cities[1 + (r.cust_id % 5)]);
        IF r.cust_id % 3 <> 0 THEN
            CALL eav_set_value(r.cust_id, 'device', devices[1 + (r.cust_id % 5)]);
        END IF;
        IF r.cust_id % 4 = 0 THEN
            CALL eav_set_value(r.cust_id, 'credit_limit', (500 + (r.cust_id % 10) * 250)::text);
        END IF;
        CALL eav_set_value(r.cust_id, 'contract_date', (DATE '2015-01-01' + (r.cust_id % 3000))::text);
        IF r.cust_id % 25 = 0 THEN
            CALL eav_set_value(r.cust_id, 'is_vip', 'true');
        END IF;
    END LOOP;
END $$;

-- Представление CROSSTAB: строка — абонент, столбцы — выбранные атрибуты.
-- Второй запрос crosstab задаёт фиксированный порядок столбцов, поэтому отсутствующие
-- значения становятся NULL, а не сдвигают соседние.
CREATE OR REPLACE VIEW v_cust_eav AS
SELECT c.cust_id, c.cname, c.tariff, x.email, x.city, x.device, x.credit_limit, x.contract_date, x.is_vip
  FROM crosstab(
        $q$ SELECT cust_id, attr_name, value FROM v_eav_long ORDER BY 1, 2 $q$,
        $q$ VALUES ('email'), ('city'), ('device'), ('credit_limit'), ('contract_date'), ('is_vip') $q$
       ) AS x(cust_id integer, email text, city text, device text, credit_limit text, contract_date text, is_vip text)
  JOIN cust c USING (cust_id);
