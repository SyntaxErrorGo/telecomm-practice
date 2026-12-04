# Управление системами телекоммуникаций — практические задания 2026

База данных для всех заданий — `telecomm` (дамп `telecomm_source_data_2026.sql`: абоненты `cust`,
тарифы `tariffs`, пустая таблица звонков `calls`, процедуры генерации звонков). БД поднята в Docker:

```bash
docker run -d --name telecomm_pg -e POSTGRES_PASSWORD=postgres -e POSTGRES_DB=telecomm \
  -p 127.0.0.1:5433:5432 postgres:16-alpine
docker exec -i telecomm_pg psql -U postgres -d telecomm < telecomm_source_data_2026.sql
```

| Папка | Задание | Как смотреть |
|---|---|---|
| [`task1_calls_stats/`](task1_calls_stats/) | 1. Время генерации звонков (50 тыс … 1 млн) и итоговые показатели абонентов | `./run.sh`, результаты в `results/` |
| [`task2_payments_balance/`](task2_payments_balance/) | 2. Таблица платежей, процедура `balance_calc` | `./run.sh` → `results/demo.log` |
| [`task3_eav/`](task3_eav/) | 3. Шаблон EAV, процедуры, представление CROSSTAB | `./run.sh` → `results/demo.log` |
| [`task4_variation_series/`](task4_variation_series/) | 4. Вариационные ряды (origin, возраст, длительность звонка) | `./run.sh` → `results/demo.log` |
| [`task1_calls_stats_vlad/`](task1_calls_stats_vlad/) … [`task4_variation_series_vlad/`](task4_variation_series_vlad/) | Второй вариант заданий 1–4: все объекты в схеме `vlad`, другой подход в каждом задании | `./run.sh` в каждой папке |
| [`netcap/`](netcap/) | 5. Приложение оценки пропускной способности СПД — вариант 1 (Python, FastAPI, SciPy) | `./run.sh` → http://127.0.0.1:8077 |
| [telecomm-netcap](https://github.com/SyntaxErrorGo/telecomm-netcap) | 5. Второй вариант приложения (Node.js, Express, симплекс на JS, D3) — отдельный репозиторий | `npm start` → http://127.0.0.1:8078 |

Порядок: задание 1 заполняет `calls`, от него зависят задания 2 и 4. Задания 3 и 5 независимы.
Оба варианта заданий 1–4 работают в одной базе: первый — в схеме `public`, второй — в схеме `vlad`.
Отчёт по заданию 5 и декларация об ИИ — в `netcap/docs/`.
