-- Сбор статистики. Медленные процедуры (1 и 2: ~1,4 мс/звонок) прогоняются до 100 000,
-- быстрые (3 и 4) — на всех объёмах. Последний прогон оставляет 1 000 000 звонков в таблице calls
-- для заданий 2 и 4.
\timing on
CALL measure_generation('generate_calls',   50000);
CALL measure_generation('generate_calls_2', 50000);
CALL measure_generation('generate_calls',   100000);
CALL measure_generation('generate_calls_2', 100000);
CALL measure_generation('generate_calls_3', 50000);
CALL measure_generation('generate_calls_3', 100000);
CALL measure_generation('generate_calls_3', 200000);
CALL measure_generation('generate_calls_3', 500000);
CALL measure_generation('generate_calls_3', 1000000);
CALL measure_generation('generate_calls_4', 50000);
CALL measure_generation('generate_calls_4', 100000);
CALL measure_generation('generate_calls_4', 200000);
CALL measure_generation('generate_calls_4', 500000);
CALL measure_generation('generate_calls_4', 1000000);
-- итоговые показатели абонентов по сгенерированным звонкам
SELECT * FROM v_gen_stats;
