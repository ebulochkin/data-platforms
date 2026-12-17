# ДЗ 6. Ручная загрузка NYC Taxi в Apache Cloudberry

Загрузим CSV через gpfdist, проверим распределение поездок по двум сегментам, выполним два аналитических запроса и соберём дневную витрину. Всё можно сделать в одном SSH-сеансе без клонирования репозитория и запуска `load.sh` или `load.sql`.

## Перед началом

Кластер Cloudberry 2.2.0 уже развёрнут. Используем сервер семинара, а Hadoop и Spark из предыдущих заданий здесь не требуются.

| Назначение | Значение |
| --- | --- |
| SSH с ноутбука | `team35@171.22.73.82` |
| Координатор БД | `team-05-nn` |
| База / пользователь / схема | `idp` / `team35` / `team35` |
| Общий CSV | `/srv/gpfdist/taxi_small.csv` |
| Временные файлы команды | `/srv/gpfdist/team35/` |
| Адрес gpfdist для сегментов | `gpfdist://10.5.0.10:8081/team35/` |
| Справочник | `public.taxi_zones`, только чтение |

Работаем в схеме `team35`. Повторный запуск заменит `team35_taxi` и `team35_daily` после подтверждения транзакции. Если нужно только проверить готовые результаты, воспользуйтесь [запросами в README](README.md#повторная-проверка-без-загрузки).

## Шаг 1. Подключиться и проверить учётную запись

На ноутбуке используйте тот же SSH-ключ, что и для командного кластера.

```bash
ssh team35@171.22.73.82
```

На сервере под `team35` загрузите окружение и проверьте соединение. Сохраняйте этот сеанс до конца работы.

```bash
whoami
source /usr/cloudberry-db/cloudberry-env.sh
export PGHOST=team-05-nn PGUSER=team35 PGDATABASE=idp
psql -X -w -c 'SELECT current_user, current_database();'
psql -X -w -c '\d public.taxi_zones'
```

Ожидаются `team35` и `idp`. Справочник должен содержать поля `location_id`, `borough`, `zone` и `service_zone`. При другом пользователе или БД проверьте подключение до создания файлов и таблиц.

## Шаг 2. Подготовить CSV для gpfdist

В той же оболочке проверьте общий файл.

```bash
src=/srv/gpfdist/taxi_small.csv
head -n 2 "$src"
stat -c '%s байт' "$src"
wc -l "$src"
```

В нашем файле 7 063 247 байт, 100 001 строка с заголовком. Порядок полей в заголовке должен совпасть с порядком столбцов внешней таблицы.

```text
pickup_day,pickup_zone_id,passenger_count,trip_distance,amount_cents,vendor_id,pickup_at,dropoff_at
```

Создайте уникальную копию в каталоге команды. Процесс gpfdist работает под `team`, а копия принадлежит `team35`. Для этого общедоступного образца достаточно разрешить чтение файла. Права самого каталога оставьте без изменений.

```bash
hw6_csv=$(mktemp /srv/gpfdist/team35/team35_taxi_XXXXXX.csv)
trap 'rm -f -- "$hw6_csv"' EXIT
cp "$src" "$hw6_csv"
chmod 0644 "$hw6_csv"
cmp "$src" "$hw6_csv"
rows=$(awk 'END {print NR - 1}' "$hw6_csv")
location="gpfdist://10.5.0.10:8081/team35/${hw6_csv##*/}"
printf '%s\nСтрок без заголовка — %s\n' "$location" "$rows"
```

`cmp` при совпадении ничего не выводит. Ожидается 100 000 записей. В адресе gpfdist указываем путь относительно `/srv/gpfdist/`. Переменная `hw6_csv` понадобится при уборке.

## Шаг 3. Открыть psql и начать транзакцию

В оболочке сервера передайте адрес и число строк в psql.

```bash
psql -X -w -P pager=off -v ON_ERROR_STOP=1 -v location="$location" -v rows="$rows"
```

Дальше до `\q` выполняйте команды в **одном сеансе psql**. Строки с обратной косой чертой — команды клиента. После них точка с запятой не нужна. При ошибке выполните `ROLLBACK;`. Если прервёте подключение до `COMMIT;`, сервер откатит транзакцию.

```sql
\echo :location
\echo :rows
BEGIN;
SET LOCAL search_path TO team35, pg_catalog;
SELECT current_user, current_database();
SELECT relname, relowner::regrole AS owner, obj_description(oid, 'pg_class') AS marker
FROM pg_class
WHERE relnamespace = 'team35'::regnamespace
  AND relname IN ('team35_ext', 'team35_taxi', 'team35_daily');
```

При первом запуске запрос вернёт ноль строк. При повторном допустимы только две итоговые таблицы владельца `team35` с меткой `idp-hw6-team35`. Если осталась внешняя таблица, сначала выясните, кто её использует. Следующий блок прервёт транзакцию при несовпадении реквизитов или конфликте имён.

```sql
SELECT current_user = 'team35' AND current_database() = 'idp'
       AND NOT EXISTS (
           SELECT 1 FROM pg_class
           WHERE relnamespace = 'team35'::regnamespace
             AND (relname = 'team35_ext' OR
                 (relname IN ('team35_taxi', 'team35_daily') AND
                  (relkind <> 'r' OR relowner <> 'team35'::regrole OR
                   obj_description(oid, 'pg_class') IS DISTINCT FROM 'idp-hw6-team35')))
       ) AS safe_to_load \gset
\if :safe_to_load
    \echo Можно начинать загрузку
\else
    DO $$ BEGIN RAISE EXCEPTION 'Проверьте подключение и владельцев таблиц'; END $$;
\endif
```

## Шаг 4. Создать внешнюю таблицу и проверить чтение

```sql
CREATE EXTERNAL TABLE team35.team35_ext (
    pickup_day       date,
    pickup_zone_id   integer,
    passenger_count  numeric,
    trip_distance    numeric,
    amount_cents     integer,
    vendor_id        integer,
    pickup_at        timestamp,
    dropoff_at       timestamp
)
LOCATION (:'location')
FORMAT 'CSV' (HEADER);

SELECT * FROM team35.team35_ext LIMIT 3;
SELECT count(*) AS external_rows,
       count(pickup_at) AS timestamps,
       count(DISTINCT pickup_at) AS unique_times,
       count(DISTINCT pickup_day) AS days
FROM team35.team35_ext;
```

Для файла семинара ожидаются 100 000 строк, 100 000 непустых времён посадки, 63 586 разных меток времени и шесть дат. Если число строк отличается от `:rows`, откатите транзакцию и проверьте путь, копию и заголовок CSV.

## Шаг 5. Перенести данные во внутреннюю таблицу

Ключ распределения — `pickup_at`. У него много разных значений, поэтому поездки одного дня попадут на оба сегмента. При выборе `pickup_day` все 70 495 поездок за 1 января попали бы на один сегмент.

Если таблицы ДЗ 6 уже есть, следующий блок заменит их внутри открытой транзакции. Выполняйте его только после проверки из шага 3.

```sql
DROP TABLE IF EXISTS team35.team35_daily;
DROP TABLE IF EXISTS team35.team35_taxi;

CREATE TABLE team35.team35_taxi (
    pickup_day       date NOT NULL,
    pickup_zone_id   integer NOT NULL,
    passenger_count  numeric,
    trip_distance    numeric NOT NULL,
    amount_cents     integer NOT NULL,
    vendor_id        integer,
    pickup_at        timestamp NOT NULL,
    dropoff_at       timestamp
) DISTRIBUTED BY (pickup_at);

COMMENT ON TABLE team35.team35_taxi IS 'idp-hw6-team35';
INSERT INTO team35.team35_taxi SELECT * FROM team35.team35_ext;
SELECT count(*) AS loaded, :rows AS expected FROM team35.team35_taxi;
DROP EXTERNAL TABLE team35.team35_ext;
ANALYZE team35.team35_taxi;
```

Ожидаются `INSERT 0 100000` и одинаковые значения `loaded` и `expected`. Удаление внешней таблицы оставляет загруженные данные во внутренней таблице. Временный файл удалим отдельно на шаге 10.

## Шаг 6. Проверить распределение по сегментам

```sql
SELECT gp_segment_id AS segment, count(*) AS trips
FROM team35.team35_taxi
GROUP BY gp_segment_id
ORDER BY segment;

WITH segments AS (
    SELECT gp_segment_id, count(*) AS n
    FROM team35.team35_taxi
    GROUP BY gp_segment_id
)
SELECT sum(n) AS trips, round(max(n)::numeric / min(n), 4) AS skew
FROM segments;
```

При проверке на сегменте 0 было 50 357 записей, на сегменте 1 — 49 643. Всего 100 000, отношение максимума к минимуму — 1,0144. В результате должны быть оба сегмента с перекосом не больше 2.

## Шаг 7. Выполнить два аналитических запроса

Сначала определите часы с наибольшим спросом. Суммы в `amount_cents` записаны в центах, поэтому после суммирования делим на 100.

```sql
SELECT extract(hour FROM pickup_at)::int AS pickup_hour,
       count(*) AS trips, round(sum(amount_cents) / 100.0, 2) AS revenue_usd
FROM team35.team35_taxi
GROUP BY 1
ORDER BY trips DESC, pickup_hour
LIMIT 5;
```

Больше всего посадок с 12 до 13 часов — 7 708 поездок, 216 602,92 $.

Теперь присоедините справочник, чтобы получить названия зон посадки.

```sql
SELECT z.borough, z.zone, count(*) AS trips,
       round(sum(t.amount_cents) / 100.0, 2) AS revenue_usd
FROM team35.team35_taxi AS t
JOIN public.taxi_zones AS z ON z.location_id = t.pickup_zone_id
GROUP BY z.borough, z.zone
ORDER BY revenue_usd DESC, z.borough, z.zone
LIMIT 5;
```

Самая большая выручка у JFK Airport — 620 416,07 $ за 8 035 поездок. Полный вывод обоих запросов приведён в [README](README.md#результаты-проверки-17-декабря-2026-года).

## Шаг 8. Создать дневную витрину

```sql
CREATE TABLE team35.team35_daily AS
SELECT pickup_day, count(*) AS trips,
       round(sum(amount_cents) / 100.0, 2) AS revenue_usd,
       avg(trip_distance) AS avg_distance_mi
FROM team35.team35_taxi
GROUP BY pickup_day
DISTRIBUTED BY (pickup_day);

COMMENT ON TABLE team35.team35_daily IS 'idp-hw6-team35';
ANALYZE team35.team35_daily;

SELECT pickup_day, trips, revenue_usd, round(avg_distance_mi, 3) AS avg_mi
FROM team35.team35_daily ORDER BY pickup_day;
SELECT count(*) AS days, sum(trips) AS trips, sum(revenue_usd) AS revenue_usd
FROM team35.team35_daily;
```

Ожидаются шесть дат, 100 000 поездок и 3 004 380,42 $. В исходном файле 13 поездок имеют даты до января 2024 года. Сохраняем их, чтобы итог по витрине сходился с исходным CSV.

## Шаг 9. Сверить размеры и зафиксировать результат

Размер таблиц получаем отдельным запросом. В Cloudberry вызов `pg_total_relation_size` сам обращается к сегментам.

```sql
SELECT pg_total_relation_size('team35.team35_taxi') AS taxi_bytes,
       pg_total_relation_size('team35.team35_daily') AS daily_bytes;
SELECT to_regclass('team35.team35_ext') IS NULL AS external_removed;
```

В нашем запуске таблицы заняли 7 929 856 и 163 840 байт, вместе 8 093 696 байт. Физический размер может немного отличаться. Проверьте лимит 1 ГБ и `external_removed = t`.

Если проверки прошли, подтвердите изменения и выйдите из psql. При расхождениях вместо `COMMIT;` выполните `ROLLBACK;` и затем `\q`.

```sql
COMMIT;
\q
```

## Шаг 10. Удалить временный CSV

В той же оболочке SSH под `team35` удалите только свою копию. Этот шаг нужен и после отката транзакции.

```bash
rm -f -- "$hw6_csv"
test ! -e "$hw6_csv" && echo 'Копия удалена'
trap - EXIT
stat -c '%s байт, %n' "$src"
psql -X -w -c "SELECT to_regclass('team35.team35_ext') IS NULL AS external_removed;"
```

Общий `/srv/gpfdist/taxi_small.csv` должен остаться на месте. После успешной фиксации в схеме команды остаются `team35_taxi` и `team35_daily`.

## Повторный запуск и диагностика

- Для новой загрузки повторите шаги 1–10. Сценарий использует новое имя файла при каждом запуске. Если транзакция ещё открыта, закончите её до следующей попытки.
- При `404 file open failure` сравните `\echo :location` в psql с именем файла в каталоге команды. Если сообщение содержит `Permission denied`, проверьте права 0644 у своей копии.
- При `current transaction is aborted` выполните `ROLLBACK;`, выйдите через `\q`, удалите копию на шаге 10 и устраните причину первой ошибки.
- Если запрос ожидает свободного места в очереди, дождитесь результата. Параллельные копии загрузки могут заблокировать друг друга.
