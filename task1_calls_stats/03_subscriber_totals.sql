-- Итоговые показатели абонентов по звонкам (вторая часть задания 1):
-- число исходящих/входящих, суммарная и средняя длительность, стоимость по тарифу.
CREATE OR REPLACE VIEW v_cust_call_totals AS
WITH outg AS (
    SELECT cust_from AS cust_id, count(*) AS calls_out, sum(duration) AS min_out
      FROM calls GROUP BY cust_from),
inc AS (
    SELECT cust_to AS cust_id, count(*) AS calls_in, sum(duration) AS min_in
      FROM calls GROUP BY cust_to)
SELECT c.cust_id, c.cname, c.tariff,
       COALESCE(o.calls_out, 0) AS calls_out,
       COALESCE(i.calls_in, 0)  AS calls_in,
       COALESCE(o.min_out, 0)   AS minutes_out,
       COALESCE(i.min_in, 0)    AS minutes_in,
       round(COALESCE(o.min_out, 0)::numeric / NULLIF(o.calls_out, 0), 2) AS avg_duration_out,
       t.month_fee + GREATEST(COALESCE(o.min_out, 0) - t.minutes, 0) * t.min_fee AS month_cost
  FROM cust c
  JOIN tariffs t USING (tariff)
  LEFT JOIN outg o USING (cust_id)
  LEFT JOIN inc  i USING (cust_id);

\timing on
SELECT count(*) AS calls FROM calls;
-- время формирования итоговых показателей
EXPLAIN (ANALYZE, SUMMARY) SELECT * FROM v_cust_call_totals;
SELECT * FROM v_cust_call_totals ORDER BY minutes_out DESC LIMIT 10;
