\echo '--- справочник атрибутов'
SELECT * FROM eav_attribute ORDER BY attr_id;

\echo '--- значения в «длинном» виде для одного абонента'
SELECT * FROM v_eav_long WHERE cust_id = 28284 ORDER BY attr_name;

\echo '--- то же через CROSSTAB (несколько абонентов)'
SELECT * FROM v_cust_eav WHERE cust_id BETWEEN 28281 AND 28292 ORDER BY cust_id;

\echo '--- добавление нового атрибута и значения «на лету»'
CALL eav_add_attribute('sim_type', 'text', 'Тип SIM: физическая / eSIM');
CALL eav_set_value(28284, 'sim_type', 'eSIM');
CALL eav_set_value(28284, 'credit_limit', '1500');
SELECT * FROM v_eav_long WHERE cust_id = 28284 ORDER BY attr_name;

\echo '--- контроль типа: неверное значение даты'
\set ON_ERROR_STOP off
CALL eav_set_value(28284, 'contract_date', 'не дата');
\set ON_ERROR_STOP on

\echo '--- аналитика по атрибуту: абоненты по городам и тарифам'
SELECT city, tariff, count(*) FROM v_cust_eav GROUP BY city, tariff ORDER BY city, tariff;

\echo '--- заполненность атрибутов'
SELECT a.attr_name, count(v.cust_id) AS filled FROM eav_attribute a LEFT JOIN eav_value v USING (attr_id)
 GROUP BY a.attr_name ORDER BY filled DESC;
