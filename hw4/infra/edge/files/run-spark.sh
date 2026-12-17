#!/usr/bin/env bash
set -euo pipefail
cd -- "$(dirname -- "$0")"
source ./env.sh
[[ ${1:-} =~ ^hw[0-9]+$ && -f "$1.py" ]] || exit 2
exec 9>.spark.lock
flock -n 9 || { echo "Уже запущено задание Spark" >&2; exit 1; }
log=$(mktemp "$PWD/$1.XXXXXX.log")
echo "Журнал Spark на nn: $log"
trap 'tail -60 "$log" >&2' ERR
timeout 15m spark-submit --master yarn --deploy-mode client --name "$1-colours" "$1.py" >"$log" 2>&1
app=$(sed -nE 's/^APP_ID=(application_[0-9]+_[0-9]+)$/\1/p' "$log")
[[ -n "$app" ]]
# CLI Hadoop использует Java 11 из hadoop-env.sh.
for attempt in {1..20}; do
    status=$("$HADOOP_HOME/bin/yarn" application -status "$app")
    if grep -Eq '^[[:space:]]*State *: FINISHED' <<<"$status"; then break; fi
    sleep 3
done
grep -Eq '^[[:space:]]*Application-Type *: SPARK' <<<"$status"
grep -Eq '^[[:space:]]*State *: FINISHED' <<<"$status"
grep -Eq '^[[:space:]]*Final-State *: SUCCEEDED' <<<"$status"
echo "$app SPARK FINISHED SUCCEEDED"
grep '^HDFS ' "$log"
