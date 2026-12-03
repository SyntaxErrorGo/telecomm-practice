-- Задание 5. Схема данных приложения оценки пропускной способности СПД.
-- Выполняется поверх БД telecomm (таблицы cust, tariffs, calls из telecomm_source_data_2026.sql).

-- Полосы пропускания по тарифам абонентов (договорный минимум и максимальный запрос), Мбит/с
CREATE TABLE IF NOT EXISTS net_tariff_band (
    tariff        varchar(255) PRIMARY KEY REFERENCES tariffs(tariff),
    contract_min  numeric(12,2) NOT NULL CHECK (contract_min >= 0),
    demand_max    numeric(12,2) NOT NULL CHECK (demand_max >= contract_min)
);
INSERT INTO net_tariff_band(tariff, contract_min, demand_max) VALUES
    ('Mini',   5,   50),
    ('Middle', 20,  200),
    ('Maxi',   50,  500)
ON CONFLICT (tariff) DO NOTHING;

-- Топология сети (вариант сети)
CREATE TABLE IF NOT EXISTS net_topology (
    topo_id     serial PRIMARY KEY,
    name        text NOT NULL,
    created_at  timestamptz NOT NULL DEFAULT now(),
    params      jsonb NOT NULL DEFAULT '{}'::jsonb      -- параметры генерации
);

-- Узлы сети. kind: gateway (шлюз в Интернет), core (транзитный), edge (узел доступа)
CREATE TABLE IF NOT EXISTS net_node (
    topo_id     integer NOT NULL REFERENCES net_topology(topo_id) ON DELETE CASCADE,
    node_id     integer NOT NULL,
    kind        text NOT NULL CHECK (kind IN ('gateway','core','edge')),
    capacity    numeric(12,2) NOT NULL CHECK (capacity >= 0),  -- S_k, Мбит/с
    uplink      numeric(12,2),                                  -- для gateway: канал в Интернет
    layer       integer NOT NULL DEFAULT 0,
    pos_x       double precision NOT NULL DEFAULT 0,
    pos_y       double precision NOT NULL DEFAULT 0,
    PRIMARY KEY (topo_id, node_id)
);

-- Линии связи между узлами (направление: от шлюзов к абонентам)
CREATE TABLE IF NOT EXISTS net_link (
    topo_id     integer NOT NULL,
    link_id     serial,
    src         integer NOT NULL,
    dst         integer NOT NULL,
    capacity    numeric(12,2) NOT NULL CHECK (capacity >= 0),  -- c_ij, Мбит/с
    PRIMARY KEY (topo_id, link_id),
    FOREIGN KEY (topo_id, src) REFERENCES net_node(topo_id, node_id) ON DELETE CASCADE,
    FOREIGN KEY (topo_id, dst) REFERENCES net_node(topo_id, node_id) ON DELETE CASCADE,
    UNIQUE (topo_id, src, dst),
    CHECK (src <> dst)
);

-- Абоненты сети: подключены к узлу доступа, ссылаются на абонента из cust
CREATE TABLE IF NOT EXISTS net_subscriber (
    topo_id       integer NOT NULL,
    sub_id        serial,
    cust_id       integer NOT NULL REFERENCES cust(cust_id),
    node_id       integer NOT NULL,
    contract_min  numeric(12,2) NOT NULL CHECK (contract_min >= 0),  -- договор: x_(k,ab) >= contract_min
    demand_max    numeric(12,2) NOT NULL CHECK (demand_max >= contract_min),
    PRIMARY KEY (topo_id, sub_id),
    FOREIGN KEY (topo_id, node_id) REFERENCES net_node(topo_id, node_id) ON DELETE CASCADE
);
CREATE INDEX IF NOT EXISTS net_subscriber_node_idx ON net_subscriber(topo_id, node_id);

-- История расчётов оценок
CREATE TABLE IF NOT EXISTS net_estimate (
    est_id       serial PRIMARY KEY,
    topo_id      integer NOT NULL REFERENCES net_topology(topo_id) ON DELETE CASCADE,
    computed_at  timestamptz NOT NULL DEFAULT now(),
    status       text NOT NULL,                  -- ok | infeasible
    optimistic   numeric(14,4),                  -- min_ab max_x x_ab
    realistic    numeric(14,4),                  -- max v : x_ab >= v
    total_flow   numeric(14,4),                  -- суммарный поток при реалистическом решении
    duration_ms  integer,
    details      jsonb NOT NULL DEFAULT '{}'::jsonb
);

-- Полоса абонента по его тарифу (используется генератором)
CREATE OR REPLACE FUNCTION net_band_for_cust(p_cust integer,
                                             OUT contract_min numeric,
                                             OUT demand_max numeric)
LANGUAGE sql STABLE AS $$
    SELECT b.contract_min, b.demand_max
      FROM cust c JOIN net_tariff_band b USING (tariff)
     WHERE c.cust_id = p_cust;
$$;

-- Представление: абоненты сети с данными из cust/tariffs
CREATE OR REPLACE VIEW v_net_subscriber AS
SELECT s.topo_id, s.sub_id, s.node_id, s.cust_id, c.cname, c.gender, c.origin, c.tariff,
       EXTRACT(year FROM age(c.dob))::int AS c_age,
       s.contract_min, s.demand_max
  FROM net_subscriber s JOIN cust c USING (cust_id);

-- Представление: суммарная договорная нагрузка на узлы доступа
CREATE OR REPLACE VIEW v_net_node_load AS
SELECT n.topo_id, n.node_id, n.kind, n.capacity,
       COUNT(s.sub_id)                    AS subscribers,
       COALESCE(SUM(s.contract_min), 0)   AS contract_total,
       COALESCE(SUM(s.demand_max), 0)     AS demand_total
  FROM net_node n LEFT JOIN net_subscriber s USING (topo_id, node_id)
 GROUP BY n.topo_id, n.node_id, n.kind, n.capacity;
