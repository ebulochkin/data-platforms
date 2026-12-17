"""ДЗ4. Два TSV в HDFS → внешняя таблица Hive по датам и цветам."""
from pyspark.sql import SparkSession, functions as F


def main(spark):
    fs = spark.sparkContext._jsc.hadoopConfiguration().get("fs.defaultFS")
    if spark.sparkContext.master != "yarn" or not fs.startswith("hdfs://"):
        raise RuntimeError(f"Ожидались YARN и HDFS, получены {spark.sparkContext.master}, {fs}")
    warehouse = spark.conf.get("spark.sql.warehouse.dir")
    source = f"{warehouse}/test.db/colours"
    raw = (spark.read.option("sep", "\t").option("mode", "FAILFAST")
           .option("basePath", source).schema("colour STRING, number STRING").csv(source))
    clean = raw.select(
        F.upper(F.trim("colour")).alias("colour"),
        F.col("number").cast("bigint").alias("number"),
        F.to_date("dt", "yyyy-MM-dd").alias("dt"),
    ).dropna().where("colour <> ''")
    summary = (clean.groupBy("dt", "colour")
               .agg(F.count("*").alias("records"), F.sum("number").alias("total_number"))
               .select("colour", "records", "total_number", "dt"))
    rows = sorted((str(r.dt), r.colour, r.records, r.total_number) for r in summary.collect())
    expected = [
        ("2026-10-22", "BLEU", 1, 20), ("2026-10-22", "ROUGE", 2, 40),
        ("2026-10-23", "BLEU", 1, 50), ("2026-10-23", "ROUGE", 1, 60),
        ("2026-10-23", "VERT", 1, 40),
    ]
    if raw.count() != 6 or rows != expected:
        raise ValueError(f"Проверьте входные партиции ДЗ3. Получено {rows}")
    print(f"HDFS {source}, 6 строк, 5 групп, сумма 210")
    (summary.write.mode("overwrite").format("hive").option("fileFormat", "parquet")
     .option("path", f"{warehouse}/test.db/colours_summary")
     .partitionBy("dt").saveAsTable("test.colours_summary"))


if __name__ == "__main__":
    session = SparkSession.builder.enableHiveSupport().getOrCreate()
    try:
        session.sparkContext.setLogLevel("WARN")
        print(f"APP_ID={session.sparkContext.applicationId}", flush=True)
        main(session)
    finally:
        session.stop()
