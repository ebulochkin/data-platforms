\set ON_ERROR_STOP on
BEGIN;
SET LOCAL search_path TO team35, pg_catalog;
SELECT current_user, current_database();
SELECT current_user = 'team35' AND current_database() = 'idp'
       AND NOT EXISTS (
           SELECT 1 FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace
           WHERE n.nspname = 'team35'
             AND c.relname IN ('team35_daily', 'team35_taxi')
             AND obj_description(c.oid, 'pg_class') IS DISTINCT FROM 'idp-hw6-team35'
       ) AS safe_to_load \gset
\if :safe_to_load
\else
    DO $$ BEGIN RAISE EXCEPTION 'Проверьте БД, пользователя и принадлежность таблиц ДЗ6'; END $$;
\endif

CREATE EXTERNAL TABLE team35.team35_ext (
    pickup_day date,
    pickup_zone_id integer,
    passenger_count numeric,
    trip_distance numeric,
    amount_cents integer,
    vendor_id integer,
    pickup_at timestamp,
    dropoff_at timestamp
) LOCATION (:'location') FORMAT 'CSV' (HEADER);

SELECT count(*) AS external_rows FROM team35.team35_ext \gset
\echo Прочитано через gpfdist :external_rows
SELECT :external_rows = :rows AS complete \gset
\if :complete
\else
    DO $$ BEGIN RAISE EXCEPTION 'Число строк CSV и внешней таблицы различается'; END $$;
\endif

-- Заменяем только созданные этим сценарием таблицы, внутри одной транзакции.
DROP TABLE IF EXISTS team35.team35_daily;
DROP TABLE IF EXISTS team35.team35_taxi;
CREATE TABLE team35.team35_taxi (
    pickup_day date NOT NULL,
    pickup_zone_id integer NOT NULL,
    passenger_count numeric,
    trip_distance numeric NOT NULL,
    amount_cents integer NOT NULL,
    vendor_id integer,
    pickup_at timestamp NOT NULL,
    dropoff_at timestamp
) DISTRIBUTED BY (pickup_at);
COMMENT ON TABLE team35.team35_taxi IS 'idp-hw6-team35';
INSERT INTO team35.team35_taxi SELECT * FROM team35.team35_ext;
DROP EXTERNAL TABLE team35.team35_ext;
ANALYZE team35.team35_taxi;

SELECT gp_segment_id AS segment, count(*) AS trips
FROM team35.team35_taxi GROUP BY 1 ORDER BY 1;
WITH distribution AS (
    SELECT gp_segment_id AS seg, count(*) AS trips
    FROM team35.team35_taxi GROUP BY 1
)
SELECT sum(trips) = :rows AND count(*) = 2 AND min(seg) = 0 AND max(seg) = 1
       AND max(trips) <= 2 * min(trips) AS balanced
FROM distribution \gset
\if :balanced
\else
    DO $$ BEGIN RAISE EXCEPTION 'Потеря строк или перекос сегментов'; END $$;
\endif

-- 1. Часы с наибольшим спросом, по местному времени посадки.
SELECT extract(hour FROM pickup_at)::int AS pickup_hour, count(*) AS trips,
       round(sum(amount_cents) / 100.0, 2) AS revenue_usd
FROM team35.team35_taxi GROUP BY 1 ORDER BY trips DESC, 1 LIMIT 5;

-- 2. Зоны с наибольшей выручкой.
SELECT z.borough, z.zone, count(*) AS trips,
       round(sum(t.amount_cents) / 100.0, 2) AS revenue_usd
FROM team35.team35_taxi t
JOIN public.taxi_zones z ON t.pickup_zone_id = z.location_id
GROUP BY z.borough, z.zone ORDER BY revenue_usd DESC, z.borough, z.zone LIMIT 5;

CREATE TABLE team35.team35_daily AS
SELECT pickup_day, count(*) AS trips, round(sum(amount_cents) / 100.0, 2) AS revenue_usd,
       avg(trip_distance) AS avg_distance_mi
FROM team35.team35_taxi GROUP BY pickup_day
DISTRIBUTED BY (pickup_day);
COMMENT ON TABLE team35.team35_daily IS 'idp-hw6-team35';
ANALYZE team35.team35_daily;
SELECT pickup_day, trips, revenue_usd, round(avg_distance_mi, 3) AS avg_mi
FROM team35.team35_daily ORDER BY pickup_day;
SELECT count(*) AS days, sum(trips) AS total_rows, sum(revenue_usd) AS revenue_usd
FROM team35.team35_daily;
-- Оценка размера обращается к сегментам сама. Выполняем отдельно от агрегации.
SELECT pg_total_relation_size('team35.team35_taxi') AS taxi_bytes,
       pg_total_relation_size('team35.team35_daily') AS daily_bytes \gset
\echo Размеры в байтах: team35_taxi :taxi_bytes team35_daily :daily_bytes
SELECT sum(amount_cents) AS raw_cents FROM team35.team35_taxi \gset
SELECT sum(trips) = :rows AND sum(revenue_usd) * 100 = :raw_cents AS totals_match
FROM team35.team35_daily \gset
SELECT :'totals_match'::boolean AND :taxi_bytes + :daily_bytes < 1000000000
       AND to_regclass('team35.team35_ext') IS NULL AS verified \gset
\if :verified
    COMMIT;
\else
    DO $$ BEGIN RAISE EXCEPTION 'Неверные итоги, превышен лимит или осталась внешняя таблица'; END $$;
\endif
SELECT to_regclass('team35.team35_ext') IS NULL AS external_removed;
