# Задание 5. Приложение определения пропускной способности телекоммуникационной сети

Веб‑приложение: топология СПД хранится в PostgreSQL (в той же БД `telecomm`, что и абоненты `cust`
и тарифы `tariffs` из `telecomm_source_data_2026.sql`), оценка пропускной способности считается
решением задач линейного программирования (SciPy / HiGHS), интерфейс — браузер.

## Что умеет (требования с занятия)

1. **Ввод / загрузка топологии СПД** — генератор случайной слоистой сети (3 шлюза в Интернет,
   транзитные узлы, узлы доступа; средняя степень узла ≈ 3) или импорт JSON. Абоненты сети
   берутся из таблицы `cust`, полоса абонента определяется его тарифом (`net_tariff_band`).
2. **Отображение** — граф сети (vis-network): шлюзы, узлы, линии, абоненты; после расчёта на
   линиях показывается поток / ёмкость и цветом — загрузка.
3. **Ввод / изменение параметров СПД** — пропускные способности линий `c_ij`, мощности узлов `S_k`,
   каналы шлюзов в Интернет, договорные минимумы и запросы абонентов; добавление/удаление узлов,
   линий, абонентов. Всё сохраняется в БД.
4. **Расчёт оценки сети** — оптимистическая и реалистическая оценки (см. ниже), история расчётов
   в таблице `net_estimate`.

## Математическая модель

Переменные: поток `x_ij` по каждой линии (направление от шлюзов к абонентам) и поток доступа
`x_(k,ab)` от узла доступа `k` к абоненту `ab`.

Ограничения:

| | |
|---|---|
| линия | `0 ≤ x_ij ≤ c_ij` |
| узел k (не шлюз) | баланс `Σ_i x_ik = Σ_j x_kj + Σ_ab x_(k,ab)`, мощность `Σ_i x_ik ≤ S_k` |
| шлюз g | `Σ_j x_gj ≤ min(S_g, uplink_g)` |
| абонент ab | договор `x_(k,ab) ≥ contract_ab`; опционально запрос `x_(k,ab) ≤ demand_ab` |

* **Оптимистическая оценка** — для каждого абонента решается своя задача `max x_ab`
  (столько задач ЛП, сколько абонентов), оценка сети `= min_ab max x_ab`.
* **Реалистическая оценка** — одна задача `max v` при `x_ab ≥ v` для всех абонентов
  (гарантированная полоса каждому). Затем при найденном `v` максимизируется суммарный поток —
  это распределение показывается на графе как загрузка линий и узлов.
* Если договорные минимумы невыполнимы — статус `infeasible`.

Реализация: `app/model.py`.

## Запуск

```bash
# 1. PostgreSQL с БД telecomm (пример — Docker)
docker run -d --name telecomm_pg -e POSTGRES_PASSWORD=postgres -e POSTGRES_DB=telecomm \
  -p 127.0.0.1:5433:5432 postgres:16-alpine
docker exec -i telecomm_pg psql -U postgres -d telecomm < telecomm_source_data_2026.sql

# 2. Python-окружение
python3 -m venv .venv && .venv/bin/pip install -r requirements.txt

# 3. Приложение (схема sql/01_schema.sql применяется автоматически при старте)
./run.sh            # http://127.0.0.1:8077
```

Строка подключения задаётся переменной `NETCAP_DSN`
(по умолчанию `postgresql://postgres:postgres@127.0.0.1:5433/telecomm`).

Тесты модели: `.venv/bin/python -m tests.test_model`.

## Структура

```
app/main.py       REST API (FastAPI) и раздача интерфейса
app/model.py      задачи ЛП: оптимистическая / реалистическая оценки
app/topology.py   генератор слоистой топологии со средней степенью ≈ 3
app/db.py         подключение к PostgreSQL
sql/01_schema.sql таблицы net_*, функция net_band_for_cust, представления
static/index.html интерфейс (vis-network)
examples/sketch.json  сеть с конспекта: узлы 1–14, абоненты 31–39, x_12,31 ≥ 100, S_4 = 2000, S_5 = 4000
tests/test_model.py   проверки модели и генератора
docs/REPORT.md        отчёт по заданию
docs/AI_DECLARATION.md декларация о применении ИИ
```

## Основные точки API

| Метод | Путь | Назначение |
|---|---|---|
| GET | `/api/topologies` | список сетей с последней оценкой |
| POST | `/api/topologies/generate` | сгенерировать сеть `{n_nodes, n_gateways, n_subscribers, seed, target_degree, cust_filter}` |
| POST | `/api/topologies/import` | импорт JSON |
| GET/DELETE | `/api/topologies/{id}` | получить / удалить |
| POST/PATCH/DELETE | `/api/topologies/{id}/nodes[/{node_id}]` | узлы (мощность, тип, uplink, позиция) |
| POST/PATCH/DELETE | `/api/topologies/{id}/links[/{link_id}]` | линии (ёмкость) |
| POST/PATCH/DELETE | `/api/topologies/{id}/subscribers[/{sub_id}]` | абоненты (узел, договор, запрос) |
| POST | `/api/topologies/{id}/estimate` | расчёт `{use_demand_cap, save}` |
| GET | `/api/topologies/{id}/estimates` | история расчётов |
| GET | `/api/cust/search?q=` | поиск абонента в `cust` |
