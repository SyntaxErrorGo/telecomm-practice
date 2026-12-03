-- Задание 3. Шаблон EAV (Entity–Attribute–Value) для абонентов.
-- Сущность — абонент (cust). Атрибуты описываются в eav_attribute, значения хранятся
-- в eav_value по одному на (абонент, атрибут). Тип значения контролируется процедурой.

CREATE TABLE IF NOT EXISTS eav_attribute (
    attr_id     serial PRIMARY KEY,
    attr_name   text NOT NULL UNIQUE,
    data_type   text NOT NULL CHECK (data_type IN ('text','int','numeric','date','bool')),
    description text
);

CREATE TABLE IF NOT EXISTS eav_value (
    cust_id     integer NOT NULL REFERENCES cust(cust_id) ON DELETE CASCADE,
    attr_id     integer NOT NULL REFERENCES eav_attribute(attr_id) ON DELETE CASCADE,
    value_text  text,
    value_num   numeric,
    value_date  date,
    value_bool  boolean,
    updated_at  timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (cust_id, attr_id)
);
CREATE INDEX IF NOT EXISTS eav_value_attr_idx ON eav_value(attr_id);

-- Процедура добавления атрибута
CREATE OR REPLACE PROCEDURE eav_add_attribute(IN p_name text, IN p_type text, IN p_descr text DEFAULT NULL)
LANGUAGE plpgsql AS $$
BEGIN
    INSERT INTO eav_attribute(attr_name, data_type, description)
    VALUES (p_name, p_type, p_descr)
    ON CONFLICT (attr_name) DO UPDATE SET data_type = EXCLUDED.data_type,
                                          description = COALESCE(EXCLUDED.description, eav_attribute.description);
    RAISE NOTICE 'Атрибут "%" (%) добавлен', p_name, p_type;
END;
$$;

-- Процедура добавления/обновления значения для абонента и атрибута.
-- Значение передаётся текстом и приводится к типу атрибута; ошибка приведения — исключение.
CREATE OR REPLACE PROCEDURE eav_set_value(IN p_cust integer, IN p_attr text, IN p_value text)
LANGUAGE plpgsql AS $$
DECLARE
    a eav_attribute%ROWTYPE;
BEGIN
    SELECT * INTO a FROM eav_attribute WHERE attr_name = p_attr;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Атрибут "%" не описан, сначала вызовите eav_add_attribute', p_attr;
    END IF;
    IF NOT EXISTS (SELECT 1 FROM cust WHERE cust_id = p_cust) THEN
        RAISE EXCEPTION 'Абонент % не найден', p_cust;
    END IF;
    INSERT INTO eav_value(cust_id, attr_id, value_text, value_num, value_date, value_bool)
    VALUES (p_cust, a.attr_id,
            CASE WHEN a.data_type = 'text' THEN p_value END,
            CASE WHEN a.data_type IN ('int','numeric') THEN p_value::numeric END,
            CASE WHEN a.data_type = 'date' THEN p_value::date END,
            CASE WHEN a.data_type = 'bool' THEN p_value::boolean END)
    ON CONFLICT (cust_id, attr_id) DO UPDATE
       SET value_text = EXCLUDED.value_text, value_num = EXCLUDED.value_num,
           value_date = EXCLUDED.value_date, value_bool = EXCLUDED.value_bool,
           updated_at = now();
END;
$$;

-- Универсальное «длинное» представление: значение одной строкой независимо от типа
CREATE OR REPLACE VIEW v_eav_long AS
SELECT v.cust_id, a.attr_name, a.data_type,
       COALESCE(v.value_text, v.value_num::text, v.value_date::text, v.value_bool::text) AS value
  FROM eav_value v JOIN eav_attribute a USING (attr_id);
