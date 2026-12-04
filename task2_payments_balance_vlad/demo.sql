TRUNCATE vlad.charge, vlad.payment, vlad.account;
INSERT INTO vlad.account(cust_id, period_start, balance)
SELECT cust_id, DATE '2022-01-01', 500 FROM cust;
INSERT INTO vlad.payment(cust_id, payment_date, amount)
SELECT cust_id, TIMESTAMP '2022-02-05', 300 FROM cust WHERE cust_id % 3 = 0;

SELECT cust_from AS demo FROM calls
 WHERE call_time < '2022-03-01' GROUP BY cust_from ORDER BY sum(duration) DESC LIMIT 1 \gset

\echo '== состояние счёта до расчёта'
SELECT * FROM vlad.account_state WHERE cust_id = :demo;

\echo '== 2022-01-15: период не закрыт, функция вернула 0'
SELECT vlad.balance_calc(:demo, DATE '2022-01-15') AS periods_closed;

\echo '== 2022-04-10: закрываются сразу три периода'
SELECT vlad.balance_calc(:demo, DATE '2022-04-10') AS periods_closed;
SELECT * FROM vlad.charge WHERE cust_id = :demo ORDER BY period_start;
SELECT * FROM vlad.account_state WHERE cust_id = :demo;

\echo '== повторный вызов той же датой ничего не меняет'
SELECT vlad.balance_calc(:demo, DATE '2022-04-10') AS periods_closed;

\echo '== платёж зачисляется триггером сразу'
INSERT INTO vlad.payment(cust_id, payment_date, amount) VALUES (:demo, '2022-04-11', 1000);
SELECT balance FROM vlad.account WHERE cust_id = :demo;

\echo '== массовый расчёт на 2022-03-15'
\timing on
SELECT count(*) AS accounts, sum(vlad.balance_calc(cust_id, DATE '2022-03-15')) AS periods_closed
  FROM vlad.account;
\timing off

\echo '== итог по тарифам'
SELECT tariff, count(*) AS n, round(avg(balance), 2) AS avg_balance,
       count(*) FILTER (WHERE balance < 0) AS in_debt
  FROM vlad.account_state GROUP BY tariff ORDER BY tariff;
