"""Exercise grant and wait lock order with independent real PostgreSQL sessions."""
import os
from pathlib import Path
import subprocess
import sys

sys.path.insert(0, str(Path(__file__).resolve().parent))
from check_wait_host import (ENV, PSQL, ROOT, as_worker, command, expect,
                             install_worker, overlap, replay, seed, sql)

BASE = ROOT / "deploy/execution-waits/postgres.sql"
GRANTS = ROOT / "deploy/execution-waits/consent-grants.sql"


def as_authority(statement):
    return "SET ROLE wait_fixture_authority;\n" + statement


def install(migration):
    sql(BASE.read_text())
    install_worker()
    seed("legacy-before-migration")
    sql(migration)
    sql("""
    DO $$ BEGIN
      IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'wait_fixture_authority') THEN
        CREATE ROLE wait_fixture_authority NOLOGIN;
      END IF;
    END $$;
    GRANT USAGE ON SCHEMA bizkit_wait TO wait_fixture_authority;
    GRANT EXECUTE ON FUNCTION bizkit_wait.open_granted_wait(
        text,text,text,text,text,text,text,bigint,bigint) TO wait_fixture_worker;
    GRANT EXECUTE ON FUNCTION bizkit_wait.withdraw_grant(text,text,text,text)
      TO wait_fixture_authority;
    """)


def provision(grant, tenant="school"):
    sql(f"INSERT INTO bizkit_wait.consent_grants VALUES ('home','{tenant}','{grant}',NULL);")


def open_wait(run, grant, tenant="school", deadline=4102444800000):
    return f"""SELECT bizkit_wait.open_granted_wait(
      'home','{tenant}','{run}','feedback','{grant}','v1','corr',1,{deadline});"""


def withdraw(grant, token="rev", tenant="school"):
    return f"SELECT bizkit_wait.withdraw_grant('home','{tenant}','{grant}','{token}');"


def assert_refused(statement, role=as_worker):
    result = subprocess.run(PSQL, env=ENV, text=True, input=role(statement),
                            capture_output=True, timeout=5)
    assert result.returncode != 0, result
    return result.stderr


def active():
    assert sql(as_worker(command("legacy-before-migration", "signal", "old", feedback=True))).startswith("resolved|")
    provision("class")
    provision("class", "other")
    provision("another")
    for run in ("student-a", "student-b"):
        assert sql(as_worker(open_wait(run, "class"))) == "opened"
    assert sql(as_worker(open_wait("student-b", "class"))) == "existing"
    assert sql(as_worker(open_wait("student-b", "another"))) == "wait_conflict"
    assert sql(as_worker(open_wait("student-c", "class", "other"))) == "opened"
    assert sql(as_worker(open_wait("unknown", "missing"))) == "unknown_grant"
    assert "permission denied" in assert_refused(withdraw("class"))
    assert "permission denied" in assert_refused(
        "UPDATE bizkit_wait.consent_grants SET withdrawal_id='unauthorized';")
    assert "permission denied" in assert_refused(command("student-a", "signal", "id", feedback=True),
                                                 as_authority)
    assert "immutable wait consent grant" in assert_refused(
        "UPDATE bizkit_wait.waits SET consent_grant_id='another' WHERE run_id='student-b';",
        role=lambda statement: statement)

    # Independent waits can commit while a sibling transaction holds a shared
    # grant lock. Both committed progress receipts precede the withdrawal.
    first, second = overlap(command("student-a", "signal", "a", feedback=True),
                            command("student-b", "signal", "b", feedback=True), blocks=False)
    expect(first[0], "resolved")
    expect(second, "resolved")

    assert sql(as_worker(open_wait("queued", "class", deadline=3))) == "opened"
    expect(sql(as_worker(command("queued", "timeout", "timer"))), "resolved")
    assert sql(as_worker(open_wait("still-waiting", "class"))) == "opened"

    first, second = overlap(withdraw("class"), command("queued", "dispatch", "reminder"),
                            first_role=as_authority)
    assert first == ["withdrawn"]
    expect(second, "grant_withdrawn")
    expect(sql(as_worker(command("still-waiting", "signal", "late", feedback=True))), "grant_withdrawn")
    assert sql(as_worker(open_wait("new", "class"))) == "grant_withdrawn"
    assert sql(as_authority(withdraw("class"))) == "existing"
    assert sql(as_authority(withdraw("class", "different"))) == "withdrawal_conflict"
    assert sql("SELECT count(*) FROM bizkit_wait.waits WHERE consent_grant_id='class' AND "
               "tenant_id='school' AND progress_ref='evidence';") == "2"
    assert sql("SELECT count(*) FROM bizkit_wait.waits WHERE run_id='queued' AND dispatch_id IS NULL;") == "1"
    expect(sql(as_worker(command("student-c", "signal", "isolate", "other", feedback=True))), "resolved")

    # A withdrawal must wait behind admitted work, even though it touches
    # only the grant row. Earlier durable authorization remains historical.
    provision("reverse")
    assert sql(as_worker(open_wait("reverse", "reverse", deadline=3))) == "opened"
    expect(sql(as_worker(command("reverse", "timeout", "timer"))), "resolved")
    first, second = overlap(command("reverse", "dispatch", "send"), withdraw("reverse"),
                            second_role=as_authority)
    expect(first[0], "dispatch_admitted")
    assert second == "withdrawn"
    assert sql("SELECT dispatch_id FROM bizkit_wait.waits WHERE run_id='reverse';") == "send"

    provision("rollback")
    first, second = overlap(withdraw("rollback"), open_wait("after-rollback", "rollback"),
                            first_role=as_authority, end="ROLLBACK")
    assert first == ["withdrawn"]
    assert second == "opened"

    provision("opening")
    first, second = overlap(open_wait("before-revoke", "opening"), withdraw("opening"),
                            second_role=as_authority)
    assert first == ["opened"]
    assert second == "withdrawn"
    expect(sql(as_worker(command("before-revoke", "signal", "new", feedback=True))), "grant_withdrawn")
    print("PostgreSQL grant fences, shared lock concurrency, role separation and legacy replay passed")


def stale_control(migration):
    # Only remove the shared lock from apply. Keep open and withdrawal unchanged.
    anchor = """WHERE (g.home_id, g.tenant_id, g.grant_id) = (p_home, p_tenant, bound_grant)
    FOR SHARE;"""
    assert migration.count(anchor) == 1
    install(migration.replace(anchor, anchor.replace("\n    FOR SHARE", "")))
    provision("unlocked")
    assert sql(as_worker(open_wait("unlocked", "unlocked", deadline=3))) == "opened"
    expect(sql(as_worker(command("unlocked", "timeout", "timer"))), "resolved")

    def revoke_before_wait_releases():
        assert sql(as_authority(withdraw("unlocked"))) == "withdrawn"

    _, second = overlap("SELECT run_id FROM bizkit_wait.waits WHERE run_id='unlocked' FOR UPDATE;",
                        command("unlocked", "dispatch", "unsafe"),
                        first_role=lambda statement: statement,
                        before_release=revoke_before_wait_releases)
    expect(second, "dispatch_admitted")
    assert sql("SELECT g.withdrawal_id || ':' || w.dispatch_id FROM bizkit_wait.consent_grants g "
               "JOIN bizkit_wait.waits w ON w.consent_grant_id=g.grant_id;") == "rev:unsafe"
    print("Lock-removal control admitted a reminder after committed grant withdrawal")


if __name__ == "__main__":
    mode, *arguments = sys.argv[1:]
    migration = GRANTS.read_text()
    if mode == "--stale-control":
        assert not arguments and os.environ.get("PGDATABASE") == "bizkit_wait_grants_control_test"
        stale_control(migration)
    else:
        assert mode == "--guarded" and os.environ.get("PGDATABASE") == "bizkit_wait_grants_test"
        [vectors] = arguments
        install(migration)
        replay(Path(vectors), granted=True)
        active()
