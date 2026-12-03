"""Integration acceptance check: two real git worktrees on one Docker daemon."""
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
from threading import Barrier, Event
from tempfile import TemporaryDirectory

from db_isolation import ROOT, command, isolated_db


def query(db, sql):
    return db.docker(
        "exec", db.container, "psql", "--no-psqlrc", "-U", "postgres",
        "-d", "postgres", "-Atq", "-v", "ON_ERROR_STOP=1", "-c", sql,
        capture=True,
    ).strip()


def create_marker(db, name):
    query(db, "create table public.harness_isolation_probe (marker text); "
              f"insert into public.harness_isolation_probe values ('{name}');")


def read_marker(db):
    return query(db, "select marker from public.harness_isolation_probe;")


def exercise(a_path, b_path):
    ready = Barrier(2, timeout=480)
    checked = Barrier(2, timeout=60)
    a_cleaned = Event()
    coordinates = {}

    def verify_one(path, name):
        try:
            with isolated_db(path) as db:
                db.verify()
                coordinates[name] = (db.project, db.port, db.network, db.container)
                create_marker(db, name)
                ready.wait()
                assert all(a != b for a, b in zip(coordinates["a"], coordinates["b"]))
                assert read_marker(db) == name
                checked.wait()
                if name == "b":
                    assert a_cleaned.wait(timeout=90), "A did not finish cleanup"
                    db.check_binding()
                    assert read_marker(db) == "b"
                    print("B remains reachable with its own row after A was removed.", flush=True)
            assert not any(db.resources())
            if name == "a":
                a_cleaned.set()
        except BaseException:
            ready.abort()
            checked.abort()
            raise

    with ThreadPoolExecutor(max_workers=2) as pool:
        tasks = [pool.submit(verify_one, path, name) for path, name in ((a_path, "a"), (b_path, "b"))]
        for task in tasks:
            task.result()


def main():
    with TemporaryDirectory(prefix="trip-worktrees-") as tmp:
        roots = []
        try:
            for name in ("a", "b"):
                path = Path(tmp) / name
                command("git", "worktree", "add", "--detach", str(path), "HEAD", cwd=ROOT)
                roots.append(path)
            exercise(*roots)
        finally:
            for path in roots:
                command("git", "worktree", "remove", "--force", str(path), cwd=ROOT)
    print("Both worktrees passed migration, pgTAP and lint; data and cleanup are isolated.")


if __name__ == "__main__":
    main()
