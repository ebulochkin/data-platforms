# ДЗ 4. Автоматический запуск Spark

## Запуск с ноутбука

Понадобятся Bash, SSH, Python 3, Ansible и tar. В корне клона с ДЗ 4 заполните два файла по образцам ДЗ 1. Если файлы уже заполнены, пропустите этот блок.

```bash
cp -n hw1/infra/control-inventory.ini.example hw1/infra/control-inventory.ini
cp -n hw1/infra/edge/inventory.ini.example hw1/infra/edge/inventory.ini
```

В первом файле укажите адрес edge `2.59.80.26`, во втором — адреса nn, dn0, dn1 (`10.35.0.11`, `10.35.0.12`, `10.35.0.13`) и ключ `/home/team/.ssh/team_internal` на edge. На всех VM нужен доступ под `team` с sudo без пароля.

```bash
./hw4/infra/deploy.sh
```

Сценарий вызывает ДЗ 3, которое выполняет ДЗ 2 и ДЗ 1. Полный запуск обновляет пакеты в ДЗ 1 и перезаписывает две учебные партиции в ДЗ 3. Если HDFS, YARN, Metastore, HiveServer2 и данные ДЗ 3 уже готовы, достаточно одной команды.

```bash
./hw4/infra/deploy.sh --skip-previous
```

## Запуск с edge

В клоне на edge достаточно заполненного `hw1/infra/edge/inventory.ini`. Из корня клона выполните `./hw4/infra/edge/deploy.sh`. У него тот же флаг `--skip-previous`. После доставки с ноутбука следующие команды повторяют только ДЗ 4.

```bash
ssh team@2.59.80.26
cd /home/team/spark-ansible/hw4/infra/edge
./deploy.sh --skip-previous
```

## Что выполняется

1. [site.yml](edge/site.yml) ставит JDK 17 на три VM. При отсутствии Spark скачивает на nn архив 4.0.3 с проверкой SHA-512. Для первой установки нужны Ubuntu с apt, Apache Archive и Maven Central. Для Hadoop и Hive остаются Java 11 и Java 8.
2. Шаблоны в [templates](edge/templates/) задают HDFS из inventory, Metastore на `127.0.0.1:9083` и YARN в режиме client. Драйвер работает на nn. ApplicationMaster и один executor размещаются на двух остальных VM. Не запускайте одновременно другие тяжёлые задачи YARN.
3. [run-spark.sh](edge/files/run-spark.sh) выполняет [hw4.py](edge/files/hw4.py) от `hdfs` через spark-submit. Сессия читает TSV из `/user/hive/warehouse/test.db/colours/dt=…`. Spark приводит цвет к верхнему регистру, число к bigint, дату к date, убирает пропуски и группирует по дате и цвету. До записи проверяются шесть исходных строк и все пять групп.
4. `saveAsTable` заменяет только результат `test.colours_summary`. Формат — Hive Parquet, партиции по `dt`. Сценарий дожидается `SPARK FINISHED SUCCEEDED` по идентификатору приложения.
5. [check-hive.sh](edge/files/check-hive.sh) читает таблицу через Beeline. Проверяет тип EXTERNAL_TABLE, ParquetHiveSerDe, путь, обе даты и точные значения пяти строк. Суммы по датам равны 60 и 150. Расширение файла может быть `.c000`.

## Проверка без перезаписи

```bash
ssh team@2.59.80.26
ssh -i ~/.ssh/team_internal team@10.35.0.11
sudo -u hdfs /var/lib/hadoop/spark/check-hive.sh hw4
```

Журнал драйвера сохраняется в `/var/lib/hadoop/spark/hw4.*.log`. Идентификатор приложения есть в строке `APP_ID=`. Для диагностики контейнеров используйте `sudo -u hdfs /opt/hadoop-3.4.0/bin/yarn logs -applicationId "$APP_ID"` на nn. Пошаговые проверки приведены в [ручной инструкции](../manual-installation-hw4.md).
