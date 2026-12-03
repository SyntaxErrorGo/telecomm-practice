#!/usr/bin/env bash
# Задание 1: установка процедур, сбор статистики, итоговые показатели.
set -e
cd "$(dirname "$0")"
psqlc(){ docker exec -i telecomm_pg psql -U postgres -d telecomm -v ON_ERROR_STOP=1 "$@"; }
psqlc -q < 01_setup.sql
psqlc < 02_run_stats.sql | tee results/run_stats.log
psqlc < 03_subscriber_totals.sql | tee results/subscriber_totals.log
psqlc -At -F',' -c "SELECT 'proc_name,n_calls,elapsed_ms,per_call_us,runs' UNION ALL SELECT concat_ws(',', proc_name, n_calls, elapsed_ms, per_call_us, runs) FROM v_gen_stats" > results/gen_stats.csv
echo "Готово: results/"
