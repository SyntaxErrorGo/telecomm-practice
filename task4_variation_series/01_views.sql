-- Задание 4. Вариационные ряды по абонентам (результат — представления).
-- Вариационный ряд: значения признака (варианты), частоты, относительные частоты,
-- накопленные частоты.

-- 1. По национальности (origin) — дискретный ряд
CREATE OR REPLACE VIEW v_series_origin AS
WITH f AS (
    SELECT origin, count(*) AS freq FROM cust GROUP BY origin
)
SELECT row_number() OVER (ORDER BY freq DESC, origin)         AS rank,
       origin,
       freq,
       round(100.0 * freq / sum(freq) OVER (), 2)             AS rel_freq_pct,
       sum(freq) OVER (ORDER BY freq DESC, origin)            AS cum_freq,
       round(100.0 * sum(freq) OVER (ORDER BY freq DESC, origin) / sum(freq) OVER (), 2) AS cum_pct
  FROM f;

-- 2. По возрастным категориям — интервальный ряд (возраст из представления cust_age дампа)
CREATE OR REPLACE VIEW v_series_age AS
WITH a AS (
    SELECT c_age,
           CASE WHEN c_age < 25 THEN 1 WHEN c_age < 35 THEN 2 WHEN c_age < 45 THEN 3
                WHEN c_age < 55 THEN 4 WHEN c_age < 65 THEN 5 ELSE 6 END AS grp
      FROM cust_age
), f AS (
    SELECT grp,
           CASE grp WHEN 1 THEN 'до 25' WHEN 2 THEN '25–34' WHEN 3 THEN '35–44'
                    WHEN 4 THEN '45–54' WHEN 5 THEN '55–64' ELSE '65 и старше' END AS age_group,
           count(*) AS freq, min(c_age) AS age_min, max(c_age) AS age_max, round(avg(c_age), 1) AS age_avg
      FROM a GROUP BY grp
)
SELECT grp, age_group, age_min, age_max, age_avg, freq,
       round(100.0 * freq / sum(freq) OVER (), 2)   AS rel_freq_pct,
       sum(freq) OVER (ORDER BY grp)                AS cum_freq,
       round(100.0 * sum(freq) OVER (ORDER BY grp) / sum(freq) OVER (), 2) AS cum_pct
  FROM f ORDER BY grp;

-- 3. По средней продолжительности звонка абонента — интервальный ряд с шагом 1 минута
CREATE OR REPLACE VIEW v_cust_avg_duration AS
SELECT cust_from AS cust_id, count(*) AS calls, round(avg(duration), 2) AS avg_duration
  FROM calls GROUP BY cust_from;

DROP VIEW IF EXISTS v_series_avg_duration;
CREATE VIEW v_series_avg_duration AS
WITH b AS (
    SELECT floor(avg_duration)::int AS bin FROM v_cust_avg_duration
), f AS (
    SELECT bin, count(*) AS freq FROM b GROUP BY bin
)
SELECT bin,
       format('[%s; %s)', bin, bin + 1) AS duration_interval,
       bin + 0.5                                AS midpoint,
       freq,
       round(100.0 * freq / sum(freq) OVER (), 2) AS rel_freq_pct,
       sum(freq) OVER (ORDER BY bin)              AS cum_freq,
       round(100.0 * sum(freq) OVER (ORDER BY bin) / sum(freq) OVER (), 2) AS cum_pct
  FROM f ORDER BY bin;

-- Сводные характеристики рядов (для отчёта)
CREATE OR REPLACE VIEW v_series_summary AS
SELECT 'возраст' AS feature, count(*) AS n, round(avg(c_age), 2) AS mean,
       round(stddev_samp(c_age), 2) AS std, min(c_age) AS min, max(c_age) AS max,
       percentile_cont(0.5) WITHIN GROUP (ORDER BY c_age) AS median
  FROM cust_age
UNION ALL
SELECT 'средняя длительность звонка', count(*), round(avg(avg_duration), 2),
       round(stddev_samp(avg_duration), 2), min(avg_duration), max(avg_duration),
       percentile_cont(0.5) WITHIN GROUP (ORDER BY avg_duration)
  FROM v_cust_avg_duration;
