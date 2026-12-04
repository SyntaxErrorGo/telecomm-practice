REFRESH MATERIALIZED VIEW vlad.cust_avg_dur;
\echo '== 1. национальность (значения реже 1 % объединены)'
SELECT * FROM vlad.series_origin;
\echo '== 2. возраст по десятилетиям'
SELECT * FROM vlad.series_age;
\echo '== 3. средняя длительность звонка, интервалы по Стёрджесу'
SELECT * FROM vlad.series_duration;
\echo '== универсальная функция ряда: пол абонентов'
SELECT * FROM vlad.series('SELECT gender FROM cust');
\echo '== универсальная функция ряда: тариф'
SELECT * FROM vlad.series('SELECT tariff FROM cust');
\echo '== характеристики возраста'
SELECT round(avg(a), 2) AS mean, round(stddev(a), 2) AS sd, mode() WITHIN GROUP (ORDER BY a) AS mode,
       percentile_cont(0.5) WITHIN GROUP (ORDER BY a) AS median
  FROM (SELECT extract(year FROM age(dob)) AS a FROM cust) s;
