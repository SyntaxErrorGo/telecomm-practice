TRUNCATE vlad.attr_value, vlad.attribute RESTART IDENTITY;
SELECT vlad.attr_add('phone',    'string', 'Телефон', '^\+7\d{10}$');
SELECT vlad.attr_add('segment',  'string', 'Сегмент', '^(mass|business|vip)$');
SELECT vlad.attr_add('discount', 'number', 'Скидка, %');
SELECT vlad.attr_add('passport', 'string', 'Паспорт', '^\d{4} \d{6}$');
SELECT vlad.attr_add('autopay',  'flag',   'Автоплатёж');
SELECT vlad.attr_add('birthday', 'date',   'Дата рождения');

-- заполнение: 1500 абонентов, набор атрибутов зависит от номера
SELECT count(*) AS filled FROM (
    SELECT vlad.attr_set(cust_id, 'phone', '+7' || lpad((9000000000 + cust_id)::text, 10, '0')),
           vlad.attr_set(cust_id, 'segment', (ARRAY['mass','business','vip'])[1 + cust_id % 3]),
           vlad.attr_set(cust_id, 'birthday', dob::text),
           CASE WHEN cust_id % 2 = 0 THEN vlad.attr_set(cust_id, 'autopay', (cust_id % 4 = 0)::text) END,
           CASE WHEN cust_id % 5 = 0 THEN vlad.attr_set(cust_id, 'discount', (cust_id % 20)::text) END,
           CASE WHEN cust_id % 7 = 0 THEN vlad.attr_set(cust_id, 'passport', lpad((cust_id % 10000)::text, 4, '0') || ' ' || lpad(cust_id::text, 6, '0')) END
      FROM cust ORDER BY cust_id LIMIT 1500) s;

\echo '== атрибуты'
SELECT * FROM vlad.attribute;
\echo '== профиль абонентов через CROSSTAB'
SELECT * FROM vlad.cust_profile WHERE cust_id < 28300 ORDER BY cust_id;
\echo '== точечное чтение'
SELECT vlad.attr_get(28287, 'segment') AS segment, vlad.attr_get(28287, 'discount') AS discount;
\echo '== шаблон отклоняет неверный телефон'
\set ON_ERROR_STOP off
SELECT vlad.attr_set(28287, 'phone', '12345');
SELECT vlad.attr_set(28287, 'discount', 'много');
\set ON_ERROR_STOP on
\echo '== новый атрибут добавляется без изменения схемы'
SELECT vlad.attr_add('messenger', 'string', 'Мессенджер', '^(telegram|whatsapp|max)$');
SELECT vlad.attr_set(28287, 'messenger', 'telegram');
SELECT * FROM vlad.attr_long WHERE cust_id = 28287 ORDER BY code;
\echo '== аналитика: сегменты и автоплатёж'
SELECT segment, count(*) AS n, count(*) FILTER (WHERE autopay) AS autopay_on,
       round(avg(discount), 1) AS avg_discount
  FROM vlad.cust_profile GROUP BY segment ORDER BY segment;
