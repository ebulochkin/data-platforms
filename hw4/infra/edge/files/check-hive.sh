#!/usr/bin/env bash
set -euo pipefail
cd -- "$(dirname -- "$0")"
source /var/lib/hadoop/hive/env.sh
case "${1:-}" in
    hw4)
        table=colours_summary
        columns='colour, records, total_number, dt'
        expected=$'BLEU\t1\t20\t2026-10-22\nROUGE\t2\t40\t2026-10-22\nBLEU\t1\t50\t2026-10-23\nROUGE\t1\t60\t2026-10-23\nVERT\t1\t40\t2026-10-23'
        ;;
    hw5)
        table=colours_daily
        columns='colours, records, total_number, dt'
        expected=$'2\t3\t60\t2026-10-22\n3\t3\t150\t2026-10-23'
        ;;
    *) exit 2 ;;
esac
out=$(timeout 5m beeline -u 'jdbc:hive2://127.0.0.1:10000/test' -n hdfs \
    --force=false --silent=true --showHeader=false --outputformat=tsv2 \
    -e "DESCRIBE FORMATTED $table; SHOW PARTITIONS $table; SELECT $columns FROM $table;")
grep -qF 'ParquetHiveSerDe' <<<"$out"
grep -qF 'EXTERNAL_TABLE' <<<"$out"
grep -qF "/user/hive/warehouse/test.db/$table" <<<"$out"
diff -u <(printf '%s\n' dt=2026-10-22 dt=2026-10-23) <(grep '^dt=' <<<"$out" | sort)
actual=$(sed -n '/^dt=/,$p' <<<"$out" | grep -v '^dt=')
diff -u <(sort <<<"$expected") <(sort <<<"$actual")
echo "Hive test.$table, Parquet, 2 партиции"
sort <<<"$actual"
