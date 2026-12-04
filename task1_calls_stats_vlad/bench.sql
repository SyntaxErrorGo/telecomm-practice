\timing on
DELETE FROM vlad.bench;
SELECT 'legacy' AS generator, n, vlad.bench_run('legacy', n) AS elapsed
  FROM unnest(ARRAY[50000, 100000, 200000, 500000, 1000000]) AS n;
SELECT 'array' AS generator, n, vlad.bench_run('array', n) AS elapsed
  FROM unnest(ARRAY[50000, 100000, 200000, 500000, 1000000]) AS n;
SELECT * FROM vlad.bench_report;
SELECT count(*) AS calls_in_table FROM calls;
EXPLAIN (ANALYZE, SUMMARY) SELECT * FROM vlad.cust_summary;
SELECT * FROM vlad.cust_summary ORDER BY bill DESC LIMIT 10;
