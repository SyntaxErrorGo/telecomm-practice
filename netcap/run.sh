#!/usr/bin/env bash
# Запуск приложения. Требуется PostgreSQL с БД telecomm (см. README.md).
cd "$(dirname "$0")"
exec .venv/bin/uvicorn app.main:app --host 127.0.0.1 --port 8077 "$@"
