# ДЗ 5. Ручная настройка Prefect и запуск Spark под YARN

Соберём поток из трёх задач. Первая проверит входные партиции в HDFS. Вторая запустит Spark, посчитает дневные итоги и запишет таблицу `test.colours_daily`. Третья прочтёт её через HiveServer2 и сверит обе строки.

## Перед началом

Завершите [ДЗ 4](../hw4/manual-installation-hw4.md) и закройте сессию PySpark. Понадобятся её настройки Spark и таблица `test.colours_summary`. Все команды ниже можно выполнить без клонирования репозитория, Ansible и `deploy.sh`.

| Где выполняем команды | Пользователь | Что здесь происходит |
| --- | --- | --- |
| Edge `team-35-en`, `2.59.80.26` | `team` | Запускаем Prefect и подключаемся по SSH к nn |
| NameNode `team-35-nn`, `10.35.0.11` | `team` с `sudo -u hdfs` | Запускаем драйвер Spark и Beeline |
| `team-35-00` и `team-35-01` | Контейнеры YARN | Используем Java 17 из ДЗ 4 |

На edge нужны Python 3.12 и доступ к PyPI. На nn уже должны быть Hadoop 3.4.0, Hive 4.0.1 и Spark 4.0.3. Драйвер работает на nn в режиме `client`, потому что Metastore доступен там по адресу `thrift://127.0.0.1:9083`.

## Шаг 1. Проверить кластер и входные данные

На ноутбуке откройте соединение с edge.

```bash
ssh -o ServerAliveInterval=30 team@2.59.80.26
```

На edge проверьте Python и доступ к nn. При первом подключении сверьте ключ сервера. Для потока понадобится вход без запроса пароля.

```bash
python3 --version
ssh -i ~/.ssh/team_internal team@10.35.0.11
```

На nn под `team` проверьте состояние служб и окружение.

```bash
hostname
sudo -n -u hdfs whoami
sudo systemctl is-active postgresql hive-metastore hive-hiveserver2
sudo -u hdfs /opt/hadoop-3.4.0/bin/hdfs getconf -confKey fs.defaultFS
sudo -u hdfs /opt/hadoop-3.4.0/bin/yarn node -list
sudo -u hdfs /opt/hadoop-3.4.0/bin/yarn application -list
sudo -u hdfs /opt/hadoop-3.4.0/bin/hdfs dfs -ls -R \
  /user/hive/warehouse/test.db/colours_summary
```

Ожидаются `team-35-nn`, пользователь `hdfs`, три ответа `active`, адрес `hdfs://10.35.0.11:8020` и три NodeManager в состоянии `RUNNING`. Дождитесь завершения других приложений YARN. В HDFS должны быть каталоги `dt=2026-10-22` и `dt=2026-10-23` с файлами `part-*`. У файлов Hive допустимо окончание `.c000`.

На nn проверьте результат ДЗ 4 через Beeline в отдельной оболочке.

```bash
sudo -u hdfs /bin/bash -e <<'HIVE'
cd /var/lib/hadoop/hive
source ./env.sh
beeline -u 'jdbc:hive2://127.0.0.1:10000/test' -n hdfs --force=false \
  -e 'SELECT colour, records, total_number, dt FROM colours_summary;'
HIVE
```

Должно быть пять групп. За 22 октября для `ROUGE` в одной строке уже учтены две исходные записи. Поэтому в ДЗ 5 для подсчёта исходных записей используем `sum(records)`. Простой `count(*)` за 22 октября даст две группы вместо трёх записей.

## Шаг 2. Подготовить задание Spark на nn

На nn под `team` проверьте настройки Spark отдельно от окружения Hive.

```bash
sudo -u hdfs /bin/bash -e <<'SPARK'
cd /var/lib/hadoop/spark
source ./env.sh
"$JAVA_HOME/bin/java" -version
spark-submit --version
grep -E '^spark\.(master|submit.deployMode|sql.warehouse.dir|sql.catalogImplementation)' \
  "$SPARK_CONF_DIR/spark-defaults.conf"
SPARK
```

Ожидаются Java 17, Spark 4.0.3, `yarn`, `client`, `hdfs://10.35.0.11:8020/user/hive/warehouse` и каталог `hive`. Если отсутствует `env.sh`, выполните шаг 4 инструкции ДЗ 4.

Создайте на nn файл `hw5-manual.py`. Он читает Parquet из корня таблицы, чтобы Spark получил дату `dt` из пути каждой партиции. Запись с `overwrite` заменит учебный результат `test.colours_daily` только после сверки входа и дневных итогов.

```bash
sudo -u hdfs tee /var/lib/hadoop/spark/hw5-manual.py >/dev/null <<'PY'
"""ДЗ5. Из партиций ДЗ4 получаем дневные итоги по всем цветам."""
from pyspark.sql import SparkSession, functions as F


def main(spark):
    fs = spark.sparkContext._jsc.hadoopConfiguration().get("fs.defaultFS")
    if spark.sparkContext.master != "yarn" or not fs.startswith("hdfs://"):
        raise RuntimeError(f"Недоступны YARN или HDFS: {spark.sparkContext.master}, {fs}")
    warehouse = spark.conf.get("spark.sql.warehouse.dir")
    source = f"{warehouse}/test.db/colours_summary"
    # Файлы Hive могут оканчиваться на .c000, поэтому читаем каталог партиций.
    raw = spark.read.parquet(source)
    daily = (raw.withColumn("dt", F.to_date("dt", "yyyy-MM-dd"))
             .groupBy("dt")
             .agg(F.countDistinct("colour").alias("colours"),
                  F.sum("records").alias("records"),
                  F.sum("total_number").alias("total_number"))
             .select("colours", "records", "total_number", "dt"))
    rows = sorted((str(r.dt), r.colours, r.records, r.total_number) for r in daily.collect())
    if raw.count() != 5 or rows != [("2026-10-22", 2, 3, 60), ("2026-10-23", 3, 3, 150)]:
        raise ValueError(f"Неожиданный результат перед записью: {rows}")
    print(f"HDFS {source}, дневные итоги {rows}")
    (daily.write.mode("overwrite").format("hive").option("fileFormat", "parquet")
     .option("path", f"{warehouse}/test.db/colours_daily")
     .partitionBy("dt").saveAsTable("test.colours_daily"))


if __name__ == "__main__":
    session = SparkSession.builder.enableHiveSupport().getOrCreate()
    try:
        session.sparkContext.setLogLevel("WARN")
        print(f"APP_ID={session.sparkContext.applicationId}", flush=True)
        main(session)
    finally:
        session.stop()
PY
```

Пока только сохраните файл. Его запустит вторая задача Prefect. Вернитесь с nn на edge.

```bash
exit
```

## Шаг 3. Установить Prefect на edge

Все команды шагов 3–5 выполняйте на `team-35-en` под `team`. Пакет `python3-pip-whl` содержит установщик pip для отдельного окружения. Системный Python остаётся без пакетов Prefect.

```bash
hostname
mkdir -p ~/hw5-manual
cd ~/hw5-manual
sudo apt-get update
sudo apt-get install -y python3-pip-whl
python3 -m venv --without-pip .venv
wheels=(/usr/share/python-wheels/pip-*.whl)
PYTHONPATH="${wheels[0]}" .venv/bin/python -m pip install \
  --no-index --ignore-installed "${wheels[0]}"
.venv/bin/python -m pip install 'prefect==3.9.8'
.venv/bin/python -c 'import prefect; print(prefect.__version__)'
```

Последняя команда должна вывести `3.9.8`. Проверьте ровно тот способ подключения, который будет использовать поток.

```bash
ssh -n -o BatchMode=yes -i ~/.ssh/team_internal team@10.35.0.11 \
  'sudo -n -u hdfs test -r /var/lib/hadoop/spark/hw5-manual.py && echo OK'
```

## Шаг 4. Описать поток на edge

Создайте `~/hw5-manual/flow.py`. В ручном варианте задачи вызывают команды на nn по SSH. У каждой команды своя оболочка, поэтому переменные Java из окружения Spark не попадают в Beeline.

```bash
cd ~/hw5-manual
cat > flow.py <<'PY'
from pathlib import Path
import subprocess

from prefect import flow, task


def on_nn(script):
    result = subprocess.run(
        ["ssh", "-o", "BatchMode=yes", "-o", "ServerAliveInterval=30",
         "-i", str(Path.home() / ".ssh/team_internal"), "team@10.35.0.11",
         "sudo -n -u hdfs /bin/bash -se"],
        input=script, text=True, stdout=subprocess.PIPE, check=True,
    )
    return result.stdout.strip()


@task(retries=1, retry_delay_seconds=5)
def check_input():
    on_nn("""
    for day in 2026-10-22 2026-10-23; do
        /opt/hadoop-3.4.0/bin/hdfs dfs -test -d \
            "/user/hive/warehouse/test.db/colours_summary/dt=$day"
    done
    """)


@task
def transform():
    output = on_nn("""
    cd /var/lib/hadoop/spark
    source ./env.sh
    timeout 15m spark-submit --master yarn --deploy-mode client \
        --name hw5-colours-manual hw5-manual.py
    """)
    print(output)
    app = next(line.split("=", 1)[1] for line in output.splitlines()
               if line.startswith("APP_ID="))
    print("Идентификатор приложения", app)


@task
def verify():
    output = on_nn("""
    cd /var/lib/hadoop/hive
    source ./env.sh
    beeline -u 'jdbc:hive2://127.0.0.1:10000/test' -n hdfs \
        --force=false --silent=true --showHeader=false --outputformat=tsv2 \
        -e 'SELECT dt, colours, records, total_number FROM colours_daily;'
    """)
    rows = sorted(output.splitlines())
    if rows != ["2026-10-22\t2\t3\t60", "2026-10-23\t3\t3\t150"]:
        raise ValueError(f"Неожиданные строки Hive: {rows}")
    print(output)


@flow(name="hw5-colours-daily-manual", log_prints=True)
def daily():
    check_input()
    transform()
    verify()


if __name__ == "__main__":
    daily()
PY
```

`check=True` передаёт ошибку SSH или удалённой команды в Prefect. При неудачном запуске Spark поток не перейдёт к чтению старой таблицы.

## Шаг 5. Запустить поток

На edge используйте временный сервер Prefect и отдельный каталог для его истории. Для запуска из нового терминала повторяйте весь блок.

```bash
cd ~/hw5-manual
unset PREFECT_API_URL PREFECT_API_KEY
export PREFECT_HOME="$HOME/hw5-manual/.prefect"
export PREFECT_SERVER_ANALYTICS_ENABLED=false
export PREFECT_SERVER_EPHEMERAL_STARTUP_TIMEOUT_SECONDS=90
export PREFECT_LOGGING_COLORS=false
set -o pipefail
.venv/bin/python flow.py 2>&1 | tee run.log
```

В журнале должны завершиться `check_input`, `transform`, `verify` и сам поток со статусом `Completed`. Скопируйте идентификатор `application_…` из строки `APP_ID=` для проверки YARN. Временный сервер остановится вместе с процессом Python.

## Шаг 6. Проверить YARN, HDFS и Hive

С edge снова войдите на nn.

```bash
ssh -i ~/.ssh/team_internal team@10.35.0.11
```

На nn под `team` подставьте идентификатор из шага 5.

```bash
APP_ID=application_...
sudo -u hdfs /opt/hadoop-3.4.0/bin/yarn application -status "$APP_ID"
sudo -u hdfs /opt/hadoop-3.4.0/bin/hdfs dfs -ls -R \
  /user/hive/warehouse/test.db/colours_daily
```

Проверьте тип `SPARK`, состояние `FINISHED`, итог `SUCCEEDED` и два каталога по датам. Затем на nn откройте Beeline.

```bash
sudo -u hdfs /bin/bash
cd /var/lib/hadoop/hive
source ./env.sh
beeline -u 'jdbc:hive2://127.0.0.1:10000/test' -n hdfs --force=false
```

В приглашении Beeline выполните запросы.

```sql
SHOW PARTITIONS colours_daily;
DESCRIBE FORMATTED colours_daily;
SELECT dt, colours, records, total_number FROM colours_daily ORDER BY dt;
```

Ожидаются внешняя таблица, `ParquetHiveSerDe` и следующие строки.

| dt | colours | records | total_number |
| --- | ---: | ---: | ---: |
| 2026-10-22 | 2 | 3 | 60 |
| 2026-10-23 | 3 | 3 | 150 |

На две даты приходится шесть исходных записей с общей суммой 210. Выйдите из Beeline через `!quit`. Два раза выполните `exit`, чтобы выйти из оболочки `hdfs` и вернуться с nn на edge.

## Повторный запуск и диагностика

- Для пересчёта повторите шаги 5–6. Одновременно запускайте только один поток для этой таблицы.
- Если `check_input` завершается с ошибкой, проверьте оба каталога из шага 1 и доступ `team` к nn по ключу с edge.
- Если приложение долго остаётся в `ACCEPTED`, проверьте свободные ресурсы через `yarn node -list` и `yarn application -list` из шага 1.
- Журнал потока находится на edge в `~/hw5-manual/run.log`. Для просмотра логов контейнеров на nn выполните `sudo -u hdfs /opt/hadoop-3.4.0/bin/yarn logs -applicationId "$APP_ID"`.
