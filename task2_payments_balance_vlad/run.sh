#!/usr/bin/env bash
set -e
cd "$(dirname "$0")"
db(){ docker exec -i telecomm_pg psql -U postgres -d telecomm -v ON_ERROR_STOP=1 "$@"; }
db -q < billing.sql
db < demo.sql 2>&1 | tee results/demo.log
