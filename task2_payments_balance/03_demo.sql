-- Демонстрация работы. Звонки в БД датированы 2022-01-01 .. 2023-04-30,
-- поэтому «сегодня» для расчёта берём 2022-03-15.
\set today '''2022-03-15'''

-- Исходное состояние: начало периода 2022-01-01, стартовый баланс 300 у всех
UPDATE cust SET period_start = DATE '2022-01-01', balance = 300;
TRUNCATE payments RESTART IDENTITY;
TRUNCATE balance_log RESTART IDENTITY;

-- Платежи: у половины абонентов по одному платежу в январе 2022
INSERT INTO payments(cust_id, payment_date, amount)
SELECT cust_id, TIMESTAMP '2022-01-10' + (random() * 15) * INTERVAL '1 day', (100 + floor(random() * 5) * 100)
  FROM cust WHERE cust_id % 2 = 0;

-- Берём абонента с наибольшим числом исходящих минут в январе 2022
SELECT cust_from AS demo_cust, sum(duration) AS minutes_jan
  FROM calls WHERE call_time >= '2022-01-01' AND call_time < '2022-01-31'
 GROUP BY cust_from ORDER BY 2 DESC LIMIT 1 \gset

\echo '--- абонент до расчёта'
SELECT c.cust_id, c.cname, c.tariff, t.month_fee, t.minutes, t.min_fee, c.period_start, c.balance
  FROM cust c JOIN tariffs t USING (tariff) WHERE cust_id = :demo_cust;

\echo '--- период не завершён: сегодня 2022-01-20 -> ничего не делаем'
CALL balance_calc(:demo_cust, DATE '2022-01-20');

\echo '--- период завершён: сегодня 2022-03-15 -> начисление за 01.01-30.01'
CALL balance_calc(:demo_cust, :today);
SELECT cust_id, period_start, balance FROM cust WHERE cust_id = :demo_cust;

\echo '--- повторный вызов: второй период 31.01-01.03 тоже завершён -> ещё одно начисление'
CALL balance_calc(:demo_cust, :today);
\echo '--- третий период ещё идёт -> ничего'
CALL balance_calc(:demo_cust, :today);

SELECT * FROM balance_log WHERE cust_id = :demo_cust;

\echo '--- массовый пересчёт всех абонентов на 2022-03-15 (по два периода на каждого)'
\timing on
CALL balance_calc_all(:today);
CALL balance_calc_all(:today);
\timing off

\echo '--- распределение балансов после пересчёта'
SELECT tariff,
       count(*)                       AS subscribers,
       round(avg(balance), 2)         AS avg_balance,
       round(min(balance), 2)         AS min_balance,
       round(max(balance), 2)         AS max_balance,
       count(*) FILTER (WHERE balance < 0) AS debtors
  FROM cust GROUP BY tariff ORDER BY tariff;

\echo '--- топ-5 должников'
SELECT c.cust_id, c.cname, c.tariff, c.balance,
       (SELECT sum(minutes_used) FROM balance_log l WHERE l.cust_id = c.cust_id) AS minutes_total
  FROM cust c ORDER BY balance LIMIT 5;
