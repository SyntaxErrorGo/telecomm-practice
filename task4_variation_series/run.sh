#!/usr/bin/env bash
set -e
psqlc(){ docker exec -i telecomm_pg psql -U postgres -d telecomm -v ON_ERROR_STOP=1 "$@"; }
cd "$(dirname "$0")"
psqlc -q < 01_views.sql
psqlc < 02_demo.sql 2>&1 | tee results/demo.log
echo "Готово: results/demo.log"
