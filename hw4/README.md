# ДЗ 4. Spark под управлением YARN

Spark читает партиции `test.colours` из HDFS, группирует строки по дате и цвету и записывает внешнюю таблицу `test.colours_summary` в Parquet. Результат читает Beeline.

- [Автоматическая установка и запуск](infra/README.md)
- [Пошаговая инструкция с интерактивной сессией PySpark](manual-installation-hw4.md)
