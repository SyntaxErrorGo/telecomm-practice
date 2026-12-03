-- Задание 2. Таблица платежей и процедура подсчёта баланса абонента.

-- Абоненты: добавляем дату начала расчётного периода и баланс на эту дату
ALTER TABLE cust ADD COLUMN IF NOT EXISTS period_start date;
ALTER TABLE cust ADD COLUMN IF NOT EXISTS balance numeric(12,2) NOT NULL DEFAULT 0;

-- Платежи
CREATE TABLE IF NOT EXISTS payments (
    id_payment   serial PRIMARY KEY,
    cust_id      integer NOT NULL REFERENCES cust(cust_id),
    payment_date timestamp NOT NULL DEFAULT now(),
    amount       numeric(12,2) NOT NULL CHECK (amount > 0)
);
CREATE INDEX IF NOT EXISTS payments_cust_date_idx ON payments(cust_id, payment_date);
CREATE INDEX IF NOT EXISTS calls_from_time_idx ON calls(cust_from, call_time);

-- Журнал начислений (чтобы видеть, что именно насчитала процедура)
CREATE TABLE IF NOT EXISTS balance_log (
    log_id        serial PRIMARY KEY,
    cust_id       integer NOT NULL REFERENCES cust(cust_id),
    period_start  date NOT NULL,
    period_end    date NOT NULL,
    minutes_used  integer NOT NULL,
    month_fee     numeric(12,2) NOT NULL,
    overage_fee   numeric(12,2) NOT NULL,
    payments_sum  numeric(12,2) NOT NULL,
    balance_before numeric(12,2) NOT NULL,
    balance_after  numeric(12,2) NOT NULL,
    calculated_at timestamptz NOT NULL DEFAULT now()
);
