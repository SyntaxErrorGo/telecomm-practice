CREATE SCHEMA IF NOT EXISTS vlad;
CREATE EXTENSION IF NOT EXISTS tablefunc;

-- атрибут: тип и необязательная проверка регулярным выражением
CREATE TABLE IF NOT EXISTS vlad.attribute (
    attr_id   serial PRIMARY KEY,
    code      text NOT NULL UNIQUE,
    kind      text NOT NULL CHECK (kind IN ('string', 'number', 'date', 'flag')),
    pattern   text,
    title     text
);

-- значение хранится текстом, правильность формата гарантирует триггер
CREATE TABLE IF NOT EXISTS vlad.attr_value (
    cust_id  integer NOT NULL REFERENCES cust(cust_id) ON DELETE CASCADE,
    attr_id  integer NOT NULL REFERENCES vlad.attribute(attr_id) ON DELETE CASCADE,
    val      text NOT NULL,
    set_at   timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (cust_id, attr_id)
);

CREATE OR REPLACE FUNCTION vlad.check_value() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE a vlad.attribute%ROWTYPE;
BEGIN
    SELECT * INTO a FROM vlad.attribute WHERE attr_id = NEW.attr_id;
    CASE a.kind
        WHEN 'number' THEN PERFORM NEW.val::numeric;
        WHEN 'date'   THEN PERFORM NEW.val::date;
        WHEN 'flag'   THEN PERFORM NEW.val::boolean;
        ELSE NULL;
    END CASE;
    IF a.pattern IS NOT NULL AND NEW.val !~ a.pattern THEN
        RAISE EXCEPTION 'значение "%" не подходит под шаблон атрибута %', NEW.val, a.code;
    END IF;
    RETURN NEW;
END $$;
DROP TRIGGER IF EXISTS attr_value_check ON vlad.attr_value;
CREATE TRIGGER attr_value_check BEFORE INSERT OR UPDATE ON vlad.attr_value
    FOR EACH ROW EXECUTE FUNCTION vlad.check_value();

CREATE OR REPLACE FUNCTION vlad.attr_add(p_code text, p_kind text, p_title text DEFAULT NULL, p_pattern text DEFAULT NULL)
RETURNS integer LANGUAGE sql AS $$
    INSERT INTO vlad.attribute(code, kind, title, pattern) VALUES (p_code, p_kind, p_title, p_pattern)
    ON CONFLICT (code) DO UPDATE SET kind = EXCLUDED.kind, title = EXCLUDED.title, pattern = EXCLUDED.pattern
    RETURNING attr_id;
$$;

CREATE OR REPLACE FUNCTION vlad.attr_set(p_cust integer, p_code text, p_val text)
RETURNS boolean LANGUAGE plpgsql AS $$
DECLARE v_id integer;
BEGIN
    SELECT attr_id INTO v_id FROM vlad.attribute WHERE code = p_code;
    IF v_id IS NULL THEN
        RAISE EXCEPTION 'атрибут % не объявлен', p_code;
    END IF;
    INSERT INTO vlad.attr_value(cust_id, attr_id, val) VALUES (p_cust, v_id, p_val)
    ON CONFLICT (cust_id, attr_id) DO UPDATE SET val = EXCLUDED.val, set_at = now();
    RETURN true;
END $$;

CREATE OR REPLACE FUNCTION vlad.attr_get(p_cust integer, p_code text) RETURNS text
LANGUAGE sql STABLE AS $$
    SELECT v.val FROM vlad.attr_value v JOIN vlad.attribute a USING (attr_id)
     WHERE v.cust_id = p_cust AND a.code = p_code;
$$;

CREATE OR REPLACE VIEW vlad.attr_long AS
SELECT v.cust_id, a.code, a.kind, v.val, v.set_at
  FROM vlad.attr_value v JOIN vlad.attribute a USING (attr_id);

-- CROSSTAB: перечень столбцов задаётся вторым запросом из справочника
CREATE OR REPLACE VIEW vlad.cust_profile AS
SELECT c.cust_id, c.cname, c.tariff, x.phone, x.segment, x.discount::numeric AS discount,
       x.passport, x.autopay::boolean AS autopay, x.birthday::date AS birthday
  FROM crosstab(
        'SELECT cust_id, code, val FROM vlad.attr_long ORDER BY 1',
        'SELECT code FROM vlad.attribute WHERE code IN (''phone'',''segment'',''discount'',''passport'',''autopay'',''birthday'') ORDER BY array_position(ARRAY[''phone'',''segment'',''discount'',''passport'',''autopay'',''birthday''], code)'
       ) AS x(cust_id integer, phone text, segment text, discount text, passport text, autopay text, birthday text)
  JOIN cust c USING (cust_id);
