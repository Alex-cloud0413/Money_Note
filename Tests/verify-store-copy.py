"""Compare only disposable copies of two SwiftData snapshots. Never display ledger contents."""
import pathlib
import shutil
import sqlite3
import sys
import tempfile

TABLES = ["ZTXRECORD", "ZSUBSCRIPTIONMODEL", "ZCATEGORYMODEL", "ZBUDGETMODEL", "ZACCOUNTMODEL", "ZLEDGERMODEL"]


def snapshot(source):
    with tempfile.TemporaryDirectory(prefix="moneynote-verify-") as working:
        database = pathlib.Path(working) / "default.store"
        for suffix in ["", "-wal"]:
            path = pathlib.Path(source) / (database.name + suffix)
            if path.is_file():
                shutil.copyfile(path, str(database) + suffix)
        database.resolve(strict=True)
        db = sqlite3.connect(database)
        assert db.execute("PRAGMA integrity_check").fetchall() == [("ok",)]
        data = {}
        for table in TABLES:
            cols = [col[1] for col in db.execute("PRAGMA table_info(" + table + ")")
                    if col[1] not in ("Z_OPT", "Z_ENT", "Z_PK")]
            rows = db.execute("SELECT Z_PK," + ",".join(cols) + " FROM " + table)
            data[table] = {row[0]: dict(zip(cols, row[1:])) for row in rows}
        db.close()
        return data


if __name__ == "__main__":
    before, after = map(snapshot, sys.argv[1:3])
    errors = False
    for name, old in before.items():
        new = after[name]
        missing = old.keys() - new.keys()
        added = new.keys() - old.keys()
        changed = [key for key in old.keys() & new.keys() if old[key] != new[key]]
        fields = sorted({col for key in changed for col in old[key] if old[key][col] != new[key].get(col)})
        print(name, len(old), "->", len(new), "missing", len(missing), "added", len(added),
              "changed", len(changed), "fields", fields)
        errors |= bool(missing or changed or added)
    sys.exit(int(errors))
