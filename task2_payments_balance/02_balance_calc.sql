-- Процедура balance_calc(код абонента).
-- Расчётный период — 30 дней от cust.period_start. Если период ещё не завершился
-- (period_start + 30 дней > «сегодня»), процедура ничего не делает.
-- Иначе: 1) берётся текущий баланс; 2) считается задолженность за период:
--    абонентская плата тарифа + (минуты сверх пакета) * цена минуты;
--    3) прибавляются платежи, поступившие за период; 4) баланс и period_start обновляются.
-- Параметр p_today нужен, чтобы считать «как будто сегодня» заданная дата
-- (звонки в БД датированы 2022 годом); по умолчанию — текущая дата.

CREATE OR REPLACE PROCEDURE balance_calc(IN p_cust integer, IN p_today date DEFAULT current_date)
LANGUAGE plpgsql AS $$
DECLARE
    r_cust      cust%ROWTYPE;
    r_tariff    tariffs%ROWTYPE;
    v_start     date;
    v_end       date;
    v_minutes   integer;
    v_overage   numeric(12,2);
    v_payments  numeric(12,2);
    v_debt      numeric(12,2);
    v_balance   numeric(12,2);
BEGIN
    SELECT * INTO r_cust FROM cust WHERE cust_id = p_cust FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Абонент % не найден', p_cust;
    END IF;
    IF r_cust.period_start IS NULL THEN
        RAISE NOTICE 'Абонент %: дата начала периода не задана', p_cust;
        RETURN;
    END IF;

    v_start := r_cust.period_start;
    v_end   := v_start + 30;
    IF v_end > p_today THEN
        RAISE NOTICE 'Абонент %: период %..% не завершён (сегодня %), ничего не делаем',
                     p_cust, v_start, v_end - 1, p_today;
        RETURN;
    END IF;

    SELECT * INTO r_tariff FROM tariffs WHERE tariff = r_cust.tariff;

    -- 1. текущий баланс
    v_balance := r_cust.balance;

    -- 2. задолженность за период: минуты исходящих звонков
    SELECT COALESCE(sum(duration), 0) INTO v_minutes
      FROM calls
     WHERE cust_from = p_cust
       AND call_time >= v_start AND call_time < v_end;
    v_overage := GREATEST(v_minutes - r_tariff.minutes, 0) * r_tariff.min_fee;
    v_debt    := r_tariff.month_fee + v_overage;

    -- платежи за период
    SELECT COALESCE(sum(amount), 0) INTO v_payments
      FROM payments
     WHERE cust_id = p_cust
       AND payment_date >= v_start AND payment_date < v_end;

    -- 3. обновление баланса и переход к следующему периоду
    UPDATE cust
       SET balance = v_balance - v_debt + v_payments,
           period_start = v_end
     WHERE cust_id = p_cust;

    INSERT INTO balance_log(cust_id, period_start, period_end, minutes_used, month_fee, overage_fee,
                            payments_sum, balance_before, balance_after)
    VALUES (p_cust, v_start, v_end - 1, v_minutes, r_tariff.month_fee, v_overage,
            v_payments, v_balance, v_balance - v_debt + v_payments);

    RAISE NOTICE 'Абонент %: период %..%, минут %, плата %, сверх пакета %, платежи %, баланс % -> %',
        p_cust, v_start, v_end - 1, v_minutes, r_tariff.month_fee, v_overage, v_payments,
        v_balance, v_balance - v_debt + v_payments;
END;
$$;

-- Массовый пересчёт всех абонентов (для демонстрации и отчёта)
CREATE OR REPLACE PROCEDURE balance_calc_all(IN p_today date DEFAULT current_date)
LANGUAGE plpgsql AS $$
DECLARE
    r record;
    n integer := 0;
BEGIN
    SET LOCAL client_min_messages = warning;   -- не печатать NOTICE на каждого абонента
    FOR r IN SELECT cust_id FROM cust WHERE period_start IS NOT NULL AND period_start + 30 <= p_today LOOP
        CALL balance_calc(r.cust_id, p_today);
        n := n + 1;
    END LOOP;
    RESET client_min_messages;
    RAISE NOTICE 'Пересчитано абонентов: %', n;
END;
$$;
