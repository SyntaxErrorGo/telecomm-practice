-- Задание 1. Анализ времени генерации звонков.
-- БД: telecomm (дамп telecomm_source_data_2026.sql). В дампе уже есть:
--   generate_calls(n)   — цикл, random_cust() через курсор FETCH RELATIVE (O(N_cust) на звонок)
--   generate_calls_2(n) — один INSERT с generate_series, но random_cust() вызывается на каждую строку
--   generate_calls_3(n) — цикл, курсор FETCH ABSOLUTE
-- Добавляем generate_calls_4(n): выбор абонента по номеру строки из материализованного
-- представления cust_numrow (есть в дампе, но без данных) через индекс — O(1) на звонок.

REFRESH MATERIALIZED VIEW cust_numrow;
CREATE UNIQUE INDEX IF NOT EXISTS cust_numrow_row_idx ON cust_numrow(cust_row);

CREATE OR REPLACE FUNCTION random_cust_fast() RETURNS integer
LANGUAGE plpgsql VOLATILE AS $$
DECLARE r integer; c integer;
BEGIN
    SELECT max(cust_row) INTO r FROM cust_numrow;
    r := (floor(random() * r) + 1)::integer;        -- номер строки вычисляется один раз
    SELECT cust_id INTO c FROM cust_numrow WHERE cust_row = r;
    RETURN c;
END;
$$;

CREATE OR REPLACE PROCEDURE generate_calls_4(IN number_calls integer)
LANGUAGE plpgsql AS $$
DECLARE
    n_cust integer;
BEGIN
    SELECT max(cust_row) INTO n_cust FROM cust_numrow;
    -- Случайные номера строк считаются в материализованном CTE (один random() на звонок),
    -- затем абоненты подбираются по уникальному индексу cust_numrow(cust_row).
    INSERT INTO calls (tmp_number, cust_from, cust_to, call_time, duration)
    WITH r AS MATERIALIZED (
        SELECT g,
               (floor(random() * n_cust) + 1)::int AS r_from,
               (floor(random() * n_cust) + 1)::int AS r_to,
               random() AS t, random() AS d
          FROM generate_series(1, number_calls) AS g)
    SELECT r.g, a.cust_id, b.cust_id,
           '2022-01-01'::timestamp + INTERVAL '1 sec' * (r.t * 41817600),
           (r.d * 25 + 1)::int
      FROM r
      JOIN cust_numrow a ON a.cust_row = r.r_from
      JOIN cust_numrow b ON b.cust_row = r.r_to;
END;
$$;

-- Таблица результатов замеров
CREATE TABLE IF NOT EXISTS gen_stats (
    stat_id     serial PRIMARY KEY,
    proc_name   text NOT NULL,
    n_calls     integer NOT NULL,
    started_at  timestamptz NOT NULL,
    elapsed_ms  numeric(12,1) NOT NULL,
    per_call_us numeric(12,2) GENERATED ALWAYS AS (elapsed_ms * 1000.0 / n_calls) STORED
);

-- Замер одного прогона: очищает calls, вызывает процедуру, пишет время
CREATE OR REPLACE PROCEDURE measure_generation(IN proc_name text, IN n integer)
LANGUAGE plpgsql AS $$
DECLARE
    t0 timestamptz; t1 timestamptz;
BEGIN
    TRUNCATE calls RESTART IDENTITY;
    COMMIT;
    t0 := clock_timestamp();
    EXECUTE format('CALL %I(%s)', proc_name, n);
    t1 := clock_timestamp();
    INSERT INTO gen_stats(proc_name, n_calls, started_at, elapsed_ms)
    VALUES (proc_name, n, t0, EXTRACT(epoch FROM (t1 - t0)) * 1000);
    COMMIT;
    RAISE NOTICE '% (%): % ms', proc_name, n, round(EXTRACT(epoch FROM (t1 - t0)) * 1000);
END;
$$;

-- Представление для отчёта: таблица «процедура × объём»
CREATE OR REPLACE VIEW v_gen_stats AS
SELECT proc_name, n_calls,
       round(avg(elapsed_ms))        AS elapsed_ms,
       round(avg(per_call_us), 1)    AS per_call_us,
       count(*)                      AS runs
  FROM gen_stats
 GROUP BY proc_name, n_calls
 ORDER BY proc_name, n_calls;
