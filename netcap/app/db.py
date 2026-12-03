import os, json
import psycopg
from psycopg.rows import dict_row

DSN = os.environ.get("NETCAP_DSN", "postgresql://postgres:postgres@127.0.0.1:5433/telecomm")


def connect():
    return psycopg.connect(DSN, row_factory=dict_row)


def init_schema():
    here = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    with open(os.path.join(here, "sql", "01_schema.sql"), encoding="utf-8") as f:
        sql = f.read()
    with connect() as con:
        con.execute(sql)
        con.commit()
