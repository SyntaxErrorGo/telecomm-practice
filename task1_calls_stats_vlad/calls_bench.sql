CREATE SCHEMA IF NOT EXISTS vlad;

-- справочник абонентов в виде массива: индекс в массиве = случайное число
CREATE TABLE IF NOT EXISTS vlad.cust_pool (
    pool_id   integer PRIMARY KEY DEFAULT 1,
    ids       integer[] NOT NULL,
    n         integer NOT NULL
);
INSERT INTO vlad.cust_pool(ids, n)
SELECT array_agg(cust_id ORDER BY cust_id), count(*) FROM cust
ON CONFLICT (pool_id) DO UPDATE SET ids = EXCLUDED.ids, n = EXCLUDED.n;

-- генератор без курсоров: случайный индекс массива
CREATE OR REPLACE FUNCTION vlad.gen_calls(p_count integer) RETURNS bigint
LANGUAGE plpgsql AS $$
DECLARE
    v_ids integer[];
    v_n   integer;
    v_ins bigint;
BEGIN
    SELECT ids, n INTO v_ids, v_n FROM vlad.cust_pool WHERE pool_id = 1;
    INSERT INTO calls(cust_from, cust_to, call_time, duration)
    SELECT v_ids[1 + (random() * (v_n - 1))::int],
           v_ids[1 + (random() * (v_n - 1))::int],
           timestamp '2022-01-01' + make_interval(secs => random() * 41817600),
           1 + (random() * 25)::int
      FROM generate_series(1, p_count);
    GET DIAGNOSTICS v_ins = ROW_COUNT;
    RETURN v_ins;
END $$;

-- журнал замеров
CREATE TABLE IF NOT EXISTS vlad.bench (
    id        serial PRIMARY KEY,
    generator text NOT NULL,
    n_calls   integer NOT NULL,
    run_at    timestamptz DEFAULT now(),
    elapsed   interval NOT NULL
);

-- один замер: generator = 'legacy' (generate_calls_3 из дампа) или 'array' (vlad.gen_calls)
CREATE OR REPLACE FUNCTION vlad.bench_run(p_generator text, p_count integer) RETURNS interval
LANGUAGE plpgsql AS $$
DECLARE
    t0 timestamptz;
    dt interval;
BEGIN
    TRUNCATE calls RESTART IDENTITY;
    t0 := clock_timestamp();
    IF p_generator = 'legacy' THEN
        CALL generate_calls_3(p_count);
    ELSIF p_generator = 'array' THEN
        PERFORM vlad.gen_calls(p_count);
    ELSE
        RAISE EXCEPTION 'неизвестный генератор %', p_generator;
    END IF;
    dt := clock_timestamp() - t0;
    INSERT INTO vlad.bench(generator, n_calls, elapsed) VALUES (p_generator, p_count, dt);
    RETURN dt;
END $$;

CREATE OR REPLACE VIEW vlad.bench_report AS
SELECT generator, n_calls,
       round(extract(epoch FROM avg(elapsed))::numeric, 2)                  AS seconds,
       round(extract(epoch FROM avg(elapsed))::numeric * 1e6 / n_calls, 1) AS us_per_call,
       round(n_calls / extract(epoch FROM avg(elapsed))::numeric)          AS calls_per_sec
  FROM vlad.bench
 GROUP BY generator, n_calls
 ORDER BY generator, n_calls;

-- итоговые показатели абонентов: одним проходом по calls через FILTER
CREATE OR REPLACE VIEW vlad.cust_summary AS
WITH u AS (
    SELECT cust_from AS cust_id, 'out' AS dir, duration FROM calls
    UNION ALL
    SELECT cust_to, 'in', duration FROM calls
)
SELECT c.cust_id, c.cname, c.tariff,
       count(*) FILTER (WHERE dir = 'out')                         AS calls_out,
       count(*) FILTER (WHERE dir = 'in')                          AS calls_in,
       coalesce(sum(duration) FILTER (WHERE dir = 'out'), 0)       AS min_out,
       coalesce(sum(duration) FILTER (WHERE dir = 'in'), 0)        AS min_in,
       t.month_fee + greatest(coalesce(sum(duration) FILTER (WHERE dir = 'out'), 0) - t.minutes, 0) * t.min_fee AS bill
  FROM cust c
  JOIN tariffs t USING (tariff)
  LEFT JOIN u USING (cust_id)
 GROUP BY c.cust_id, c.cname, c.tariff, t.month_fee, t.minutes, t.min_fee;
