#!/usr/bin/env bash
set -e
cd "$(dirname "$0")"
db(){ docker exec -i telecomm_pg psql -U postgres -d telecomm -v ON_ERROR_STOP=1 "$@"; }
db -q < calls_bench.sql
db < bench.sql | tee results/bench.log
db -At -F';' -c "SELECT generator, n_calls, seconds, us_per_call, calls_per_sec FROM vlad.bench_report" > results/bench.csv
