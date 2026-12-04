CREATE SCHEMA IF NOT EXISTS vlad;

-- лицевой счёт хранится отдельно от cust, таблица абонентов не меняется
CREATE TABLE IF NOT EXISTS vlad.account (
    cust_id      integer PRIMARY KEY REFERENCES cust(cust_id),
    period_start date NOT NULL,
    balance      numeric(12,2) NOT NULL DEFAULT 0
);

CREATE TABLE IF NOT EXISTS vlad.payment (
    id_payment   serial PRIMARY KEY,
    cust_id      integer NOT NULL REFERENCES vlad.account(cust_id),
    payment_date timestamp NOT NULL DEFAULT now(),
    amount       numeric(12,2) NOT NULL CHECK (amount > 0)
);

CREATE TABLE IF NOT EXISTS vlad.charge (
    id_charge    serial PRIMARY KEY,
    cust_id      integer NOT NULL REFERENCES vlad.account(cust_id),
    period_start date NOT NULL,
    minutes      integer NOT NULL,
    amount       numeric(12,2) NOT NULL,
    UNIQUE (cust_id, period_start)
);

-- платёж сразу зачисляется на счёт триггером
CREATE OR REPLACE FUNCTION vlad.apply_payment() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
    UPDATE vlad.account SET balance = balance + NEW.amount WHERE cust_id = NEW.cust_id;
    RETURN NEW;
END $$;
DROP TRIGGER IF EXISTS payment_apply ON vlad.payment;
CREATE TRIGGER payment_apply AFTER INSERT ON vlad.payment
    FOR EACH ROW EXECUTE FUNCTION vlad.apply_payment();

-- стоимость периода по тарифу
CREATE OR REPLACE FUNCTION vlad.period_cost(p_cust integer, p_from date, p_to date,
                                            OUT minutes integer, OUT amount numeric)
LANGUAGE sql STABLE AS $$
    SELECT coalesce(sum(f.duration), 0)::int,
           t.month_fee + greatest(coalesce(sum(f.duration), 0) - t.minutes, 0) * t.min_fee
      FROM cust c
      JOIN tariffs t USING (tariff)
      LEFT JOIN calls f ON f.cust_from = c.cust_id AND f.call_time >= p_from AND f.call_time < p_to
     WHERE c.cust_id = p_cust
     GROUP BY t.month_fee, t.minutes, t.min_fee;
$$;

-- balance_calc: закрывает все завершённые 30-дневные периоды абонента на дату p_as_of.
-- Если ни один период не завершён, возвращает 0 и ничего не меняет.
CREATE OR REPLACE FUNCTION vlad.balance_calc(p_cust integer, p_as_of date DEFAULT current_date)
RETURNS integer LANGUAGE plpgsql AS $$
DECLARE
    acc    vlad.account%ROWTYPE;
    cost   record;
    closed integer := 0;
BEGIN
    SELECT * INTO acc FROM vlad.account WHERE cust_id = p_cust FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'нет лицевого счёта для абонента %', p_cust;
    END IF;
    WHILE acc.period_start + 30 <= p_as_of LOOP
        cost := vlad.period_cost(p_cust, acc.period_start, acc.period_start + 30);
        INSERT INTO vlad.charge(cust_id, period_start, minutes, amount)
        VALUES (p_cust, acc.period_start, cost.minutes, cost.amount);
        acc.period_start := acc.period_start + 30;
        acc.balance := acc.balance - cost.amount;
        closed := closed + 1;
    END LOOP;
    IF closed > 0 THEN
        UPDATE vlad.account SET period_start = acc.period_start, balance = acc.balance
         WHERE cust_id = p_cust;
    END IF;
    RETURN closed;
END $$;

CREATE OR REPLACE VIEW vlad.account_state AS
SELECT a.cust_id, c.cname, c.tariff, a.period_start, a.balance,
       (SELECT count(*) FROM vlad.charge h WHERE h.cust_id = a.cust_id)  AS periods_closed,
       (SELECT coalesce(sum(amount), 0) FROM vlad.payment p WHERE p.cust_id = a.cust_id) AS paid_total
  FROM vlad.account a JOIN cust c USING (cust_id);
