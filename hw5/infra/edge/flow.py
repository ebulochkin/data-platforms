"""Однократный поток Prefect на edge, использующий inventory ДЗ1."""
import subprocess

from prefect import flow, task


def on_nn(command):
    subprocess.run(
        ["ansible", "namenode", "--become", "--become-user", "hdfs",
         "-m", "ansible.builtin.command", "-a", command],
        check=True,
    )


@task(name="Проверка входных партиций HDFS", retries=1, retry_delay_seconds=5)
def check_input():
    for day in ("2026-10-22", "2026-10-23"):
        on_nn("/opt/hadoop-3.4.0/bin/hdfs dfs -test -d "
              f"/user/hive/warehouse/test.db/colours_summary/dt={day}")


@task(name="Запуск Spark на YARN и запись дневной витрины")
def transform():
    on_nn("/var/lib/hadoop/spark/run-spark.sh hw5")


@task(name="Чтение через HiveServer2")
def verify():
    on_nn("/var/lib/hadoop/spark/check-hive.sh hw5")


@flow(name="hw5-colours-daily", log_prints=True)
def daily():
    check_input()
    transform()
    verify()


if __name__ == "__main__":
    daily()
