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
SELECT * FROM v_gen_stats;
