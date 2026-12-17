# Как выполнить ДЗ 5

## С ноутбука

Проверьте [inventory и доступы ДЗ 4](../../hw4/infra/README.md). На edge нужны Python 3.12, apt и выход на PyPI для установки Prefect. Из корня репозитория запустите весь цикл.

```bash
./hw5/infra/deploy.sh
```

Сначала последовательно выполняются ДЗ 1–4, включая загрузку TSV и пересчёт таблицы `test.colours_summary`. Если уже прошёл автоматический запуск ДЗ 4 и на nn есть его сценарии, можно пропустить предыдущие этапы.

```bash
./hw5/infra/deploy.sh --skip-previous
```

## С edge

Из корня клона на edge с внутренним inventory выполните `./hw5/infra/edge/deploy.sh`. После доставки с ноутбука эти команды повторяют только ДЗ 5.

```bash
ssh team@2.59.80.26
cd /home/team/prefect-ansible/hw5/infra/edge
./deploy.sh --skip-previous
```

[Плейбук](edge/site.yml) ставит Prefect 3.9.8 в `~/.venvs/idp-hw5` на edge. Пакет Ubuntu `python3-pip-whl` нужен для установки pip в изолированное окружение. [Скрипт запуска](edge/deploy.sh) использует локальный временный сервер Prefect и каталог `~/.prefect-idp-hw5`. Постоянный сервер, агент и облачный аккаунт не требуются.

## Шаги потока

[Поток hw5-colours-daily](edge/flow.py) выполняет три задачи по очереди. Команды на nn идут через Ansible с inventory ДЗ 1 от имени `hdfs`.

1. Проверяет наличие двух каталогов HDFS `/user/hive/warehouse/test.db/colours_summary/dt=…`.
2. Запускает [hw5.py](edge/files/hw5.py) через `spark-submit --master yarn --deploy-mode client`. Драйвер на nn открывает сессию с Hive, проверяет YARN и HDFS, читает Parquet из каталога таблицы. Приводит дату к date, считает разные цвета, суммирует `records` и `total_number`. Для числа исходных записей нужна сумма `records`, потому что в ДЗ 4 две строки ROUGE объединены. Проверяет пять групп на входе и два дневных результата перед записью. Заменяет `test.colours_daily` с партициями по `dt`.
3. После статуса YARN `FINISHED / SUCCEEDED` отдельный клиент Beeline сверяет формат, партиции и значения строк. Ошибка любого шага прерывает поток.

| dt | colours | records | total_number |
| --- | ---: | ---: | ---: |
| 2026-10-22 | 2 | 3 | 60 |
| 2026-10-23 | 3 | 3 | 150 |

## Проверка и диагностика

Ожидается состояние потока `Completed`. Для повторного чтения результата с edge выполните команды ниже.

```bash
ssh -i ~/.ssh/team_internal team@10.35.0.11
sudo -u hdfs /var/lib/hadoop/spark/check-hive.sh hw5
sudo -u hdfs /bin/bash
source /var/lib/hadoop/hive/env.sh
beeline -u 'jdbc:hive2://127.0.0.1:10000/test' -n hdfs \
  -e 'SELECT dt, colours, records, total_number FROM colours_daily;'
exit
```

Журнал Spark расположен на nn в `/var/lib/hadoop/spark/hw5.*.log`. Если входных партиций нет, запустите ДЗ 4. При состоянии ACCEPTED проверьте свободные ресурсы YARN через `./hw2/infra/web-ui.sh` на ноутбуке.
