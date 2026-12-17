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
