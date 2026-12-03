\echo '--- 1. Вариационный ряд по национальности (топ-15 из всех)'
SELECT * FROM v_series_origin LIMIT 15;
SELECT count(*) AS origins_total FROM v_series_origin;

\echo '--- 2. Вариационный ряд по возрастным категориям'
SELECT * FROM v_series_age;

\echo '--- 3. Вариационный ряд по средней продолжительности звонка'
SELECT * FROM v_series_avg_duration;

\echo '--- сводные характеристики'
SELECT * FROM v_series_summary;

\echo '--- гистограмма возрастов (текстовая)'
SELECT age_group, freq, repeat('█', (rel_freq_pct / 2)::int) AS bar FROM v_series_age;
