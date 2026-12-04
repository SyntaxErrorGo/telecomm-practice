CREATE SCHEMA IF NOT EXISTS vlad;

-- общий шаблон ряда: value, freq, доли и накопления через оконные функции
CREATE OR REPLACE FUNCTION vlad.series(p_query text)
RETURNS TABLE (value text, freq bigint, share numeric, cum_freq numeric, cum_share numeric)
LANGUAGE plpgsql STABLE AS $$
BEGIN
    RETURN QUERY EXECUTE format($f$
        WITH g AS (SELECT v::text AS value, count(*) AS freq FROM (%s) q(v) GROUP BY v)
        SELECT value, freq,
               round(100.0 * freq / sum(freq) OVER (), 2),
               sum(freq) OVER (ORDER BY value),
               round(100.0 * sum(freq) OVER (ORDER BY value) / sum(freq) OVER (), 2)
          FROM g ORDER BY value$f$, p_query);
END $$;

-- 1. национальность: редкие значения (< 1 %) собраны в группу «прочие»
CREATE OR REPLACE VIEW vlad.series_origin AS
WITH f AS (SELECT origin, count(*) AS freq FROM cust GROUP BY origin),
     g AS (SELECT CASE WHEN freq >= 0.01 * sum(freq) OVER () THEN origin ELSE 'прочие' END AS origin, freq FROM f),
     s AS (SELECT origin, sum(freq) AS freq FROM g GROUP BY origin)
SELECT origin, freq,
       round(100.0 * freq / sum(freq) OVER (), 2)                          AS share,
       sum(freq) OVER (ORDER BY (origin = 'прочие'), freq DESC)            AS cum_freq
  FROM s ORDER BY (origin = 'прочие'), freq DESC;

-- 2. возраст: десятилетия через width_bucket
CREATE OR REPLACE VIEW vlad.series_age AS
WITH a AS (SELECT width_bucket(extract(year FROM age(dob)), 20, 80, 6) AS b FROM cust)
SELECT b AS bucket,
       CASE WHEN b = 0 THEN 'до 20' WHEN b = 7 THEN '80+' ELSE format('%s–%s', 10 + 10 * b, 19 + 10 * b) END AS age_range,
       count(*) AS freq,
       round(100.0 * count(*) / sum(count(*)) OVER (), 2) AS share,
       sum(count(*)) OVER (ORDER BY b) AS cum_freq
  FROM a GROUP BY b ORDER BY b;

-- 3. средняя длительность: число интервалов по формуле Стёрджеса k = 1 + 3.322·lg(n)
CREATE MATERIALIZED VIEW IF NOT EXISTS vlad.cust_avg_dur AS
SELECT cust_from AS cust_id, avg(duration) AS avg_dur FROM calls GROUP BY cust_from;

CREATE OR REPLACE VIEW vlad.series_duration AS
WITH p AS (SELECT count(*) AS n, min(avg_dur) AS lo, max(avg_dur) AS hi FROM vlad.cust_avg_dur),
     k AS (SELECT n, lo, hi, (1 + 3.322 * log(n))::int AS k FROM p),
     b AS (SELECT width_bucket(avg_dur, k.lo, k.hi + 1e-9, k.k) AS bucket, k.lo, k.hi, k.k FROM vlad.cust_avg_dur, k)
SELECT bucket,
       round((lo + (hi - lo) * (bucket - 1) / k)::numeric, 2) AS from_min,
       round((lo + (hi - lo) * bucket / k)::numeric, 2)       AS to_min,
       count(*) AS freq,
       round(100.0 * count(*) / sum(count(*)) OVER (), 2) AS share,
       sum(count(*)) OVER (ORDER BY bucket) AS cum_freq
  FROM b GROUP BY bucket, lo, hi, k ORDER BY bucket;
