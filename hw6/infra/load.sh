#!/usr/bin/env bash
set -eo pipefail
cd -- "$(dirname -- "${BASH_SOURCE[0]}")"
[[ $(id -un) == team35 ]] || { echo "Нужен пользователь team35" >&2; exit 1; }
source /usr/cloudberry-db/cloudberry-env.sh
set -u
export PGHOST=team-05-nn PGUSER=team35 PGDATABASE=idp
identity=$(psql -X -w -At -c 'SELECT current_user, current_database()')
[[ "$identity" == "team35|idp" ]] || { echo "Проверьте подключение: $identity" >&2; exit 1; }
source_csv=/srv/gpfdist/taxi_small.csv
file=$(mktemp /srv/gpfdist/team35/team35_taxi_XXXXXX.csv)
trap 'rm -f -- "$file"' EXIT
cp "$source_csv" "$file"
# gpfdist работает от team, а копия принадлежит team35:team35.
# Права каталога команды остаются 0750. CSV тот же, что в открытом образце.
chmod 0644 "$file"
rows=$(awk 'END {print NR - 1}' "$file")
bytes=$(stat -c %s "$file")
echo "CSV: $bytes байт, $rows строк без заголовка"
[[ $rows == 100000 && $bytes -lt 500000000 ]] || exit 1
[[ $(head -n 1 "$file") == 'pickup_day,pickup_zone_id,passenger_count,trip_distance,amount_cents,vendor_id,pickup_at,dropoff_at' ]]
psql -X -w -v ON_ERROR_STOP=1 -v rows="$rows" \
    -v location="gpfdist://10.5.0.10:8081/team35/${file##*/}" -f load.sql
rm -- "$file"
trap - EXIT
echo "Временный CSV удалён"
