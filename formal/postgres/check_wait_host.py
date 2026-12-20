"""Replay Lean decisions and test the scoped PostgreSQL entry point on a disposable database."""
import os
from pathlib import Path
import subprocess
import sys
import time

ROOT = Path(__file__).resolve().parents[2]
PSQL = ["psql", "-X", "-qAt", "-F", "|", "-v", "ON_ERROR_STOP=1"]
ENV = {**os.environ, "PGOPTIONS": "-c statement_timeout=12000"}


def sql(source):
    return subprocess.run(PSQL, input=source, env=ENV, text=True, check=True,
                          capture_output=True, timeout=15).stdout.strip()


def command(run, operation, input_id, tenant="school", feedback=False):
    extras = ", 'corr', 'evidence'" if feedback else ""
    return (f"SELECT * FROM bizkit_wait.apply('home','{tenant}','{run}','feedback',"
            f"'{operation}','{input_id}'{extras});")


def as_worker(statement):
    return "SET ROLE wait_fixture_worker;\n" + statement


def seed(run, tenant="school", expired=False, duration=60000):
    shift = -4000 if expired else 0
    length = 2000 if expired else duration
    sql(f"""
    WITH ts AS (SELECT floor(extract(epoch FROM clock_timestamp()) * 1000)::bigint AS now)
    INSERT INTO bizkit_wait.waits
      (home_id, tenant_id, run_id, wait_id, workflow_revision, correlation_key, opened_at_ms, deadline_ms)
    SELECT 'home', '{tenant}', '{run}', 'feedback', 'v1', 'corr', now + ({shift}), now + ({shift}) + {length}
    FROM ts;
    """)


def replay(path, granted=False):
    vectors = path.read_text()
    rows = [tuple(line.split("\t")) for line in vectors.splitlines()]
    assert len(rows) == 400 and all(len(r) == 19 for r in rows)
    assert len({r[:11] for r in rows}) == 400
    assert all(all(c and all(x.isalnum() or x in "_-" for x in c) for c in row)
               for row in rows)
    table = (ROOT / "formal/postgres/wait_decisions.sql").read_text()
    grant_input = ", 'class'" if granted else ""
    grant_frame = "OR (d.next_row).consent_grant_id IS DISTINCT FROM 'class'" if granted else ""
    output = sql(table + "COPY wait_vectors FROM STDIN WITH (NULL '-');\n" +
                 vectors + "\\.\n" + f"""
    SELECT count(*), count(*) FILTER (WHERE
      ROW(d.verdict, (d.next_row).workflow_revision, (d.next_row).resolved_kind,
          (d.next_row).resolved_input_id, (d.next_row).resolved_at_ms,
          (d.next_row).progress_ref, (d.next_row).withdrawal_id, (d.next_row).dispatch_id)
      IS DISTINCT FROM
      ROW(v.verdict, v.revision, v.want_kind, v.want_id, v.want_time, v.want_body,
          v.want_withdrawal, v.want_dispatch)
      OR ROW((d.next_row).home_id, (d.next_row).tenant_id, (d.next_row).run_id,
             (d.next_row).wait_id, (d.next_row).correlation_key,
             (d.next_row).opened_at_ms, (d.next_row).deadline_ms)
         IS DISTINCT FROM ROW('home','school','run','feedback','corr',1::bigint,3::bigint)
      {grant_frame})
    FROM wait_vectors AS v
    CROSS JOIN LATERAL bizkit_wait.decide(
      ROW('home','school','run','feedback','1','corr',1,3,v.kind,v.input_id,
          v.receipt_time,v.body,v.withdrawal,v.dispatch{grant_input})::bizkit_wait.waits,
      v.op,v.next_id,v.correlation,v.next_body,v.clock) AS d;
    """)
    assert output == "400|0", output
    print("400 distinct Lean/SQL decisions and immutable frames match", flush=True)


def overlap(first, second, end="COMMIT", before_release=None,
            first_role=as_worker, second_role=as_worker, blocks=True):
    with subprocess.Popen(PSQL, stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True,
                          env={**ENV, "PGAPPNAME": "wait-test-owner"}) as owner:
        try:
            owner.stdin.write(first_role("BEGIN;\n" + first) + "\n\\echo owner-ready\n")
            owner.stdin.flush()
            observed = []
            for line in owner.stdout:
                if line.strip() == "owner-ready":
                    break
                observed.append(line.strip())
            else:
                raise AssertionError("owner did not reach the lock barrier")
            with subprocess.Popen(PSQL + ["-c", second_role(second)], stdout=subprocess.PIPE,
                                  stderr=subprocess.PIPE, text=True,
                                  env={**ENV, "PGAPPNAME": "wait-test-contender"}) as contender:
                try:
                    if blocks:
                        until = time.monotonic() + 8
                        while time.monotonic() < until:
                            if sql("SELECT count(*) FROM pg_stat_activity WHERE "
                                   "application_name='wait-test-contender' AND wait_event_type='Lock';") == "1":
                                break
                            assert contender.poll() is None, contender.communicate()
                            time.sleep(0.02)
                        else:
                            raise AssertionError("contender never blocked on the row")
                    else:
                        # Completion before releasing the owner proves concurrency.
                        contender.wait(timeout=4)
                    if before_release is not None:
                        before_release()
                    owner.stdin.write(end + ";\n\\q\n")
                    owner.stdin.flush()
                    assert owner.wait(timeout=8) == 0
                    result, err = contender.communicate(timeout=8)
                    assert contender.returncode == 0, err
                    return observed, result.strip()
                finally:
                    if contender.poll() is None:
                        contender.kill()
        finally:
            if owner.poll() is None:
                owner.kill()


def expect(result, expected):
    assert result.split("|")[0] == expected, (result, expected)


def install_worker():
    sql("""
    DO $$ BEGIN
      IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'wait_fixture_worker') THEN
        CREATE ROLE wait_fixture_worker NOLOGIN;
      END IF;
    END $$;
    GRANT USAGE ON SCHEMA bizkit_wait TO wait_fixture_worker;
    GRANT EXECUTE ON FUNCTION bizkit_wait.apply(text,text,text,text,text,text,text,text)
      TO wait_fixture_worker;
    """)


def test_transactions():
    install_worker()
    refusal = subprocess.run(PSQL, env=ENV, text=True, input=as_worker(
        "UPDATE bizkit_wait.waits SET withdrawal_id = NULL;"),
        capture_output=True, timeout=5)
    assert refusal.returncode != 0 and "permission denied" in refusal.stderr
    seed("revoke-first")
    first, second = overlap(command("revoke-first", "withdraw", "rev"),
                            command("revoke-first", "signal", "reply", feedback=True))
    expect(first[0], "withdrawn")
    expect(second, "consent_withdrawn")
    assert second == "consent_withdrawn|v1|cancel||f|rev|"

    seed("rollback")
    first, second = overlap(command("rollback", "signal", "discard", feedback=True),
                            command("rollback", "signal", "winner", feedback=True), "ROLLBACK")
    expect(first[0], "resolved")
    expect(second, "resolved")
    assert sql("SELECT resolved_input_id FROM bizkit_wait.waits WHERE run_id='rollback';") == "winner"
    expect(sql(as_worker(command("rollback", "signal", "winner", feedback=True))), "existing")

    seed("duplicate")
    first, second = overlap(command("duplicate", "signal", "same", feedback=True),
                            command("duplicate", "signal", "same", feedback=True))
    expect(first[0], "resolved")
    expect(second, "existing")

    seed("queued", expired=True)
    first, second = overlap(command("queued", "timeout", "timer"),
                            command("queued", "withdraw", "rev"))
    assert first == ["resolved|v1|timeout||t||"]
    assert second == "withdrawn|v1|timeout||f|rev|"
    expect(sql(as_worker(command("queued", "dispatch", "send"))), "consent_withdrawn")

    seed("dispatch-first", expired=True)
    expect(sql(as_worker(command("dispatch-first", "timeout", "timer"))), "resolved")
    first, second = overlap(command("dispatch-first", "dispatch", "send"),
                            command("dispatch-first", "withdraw", "rev"))
    assert first == ["dispatch_admitted|v1|timeout||f||send"]
    assert second == "withdrawn|v1|timeout||f|rev|send"
    expect(sql(as_worker(command("dispatch-first", "dispatch", "send"))), "consent_withdrawn")

    seed("scope")
    seed("scope", "other")
    expect(sql(as_worker(command("scope", "withdraw", "rev"))), "withdrawn")
    expect(sql(as_worker(command("scope", "signal", "input", "other", True))), "resolved")
    expect(sql(as_worker(command("scope", "signal", "input", "missing", True))), "unknown_wait")

    seed("clock", duration=5000)
    def await_deadline():
        sql("""
        SELECT pg_sleep(greatest(0, deadline_ms / 1000.0 -
                  extract(epoch from clock_timestamp())) + 0.05)
        FROM bizkit_wait.waits WHERE run_id = 'clock';
        """)
    first, second = overlap(command("clock", "timeout", "timer"),
                            command("clock", "signal", "reply", feedback=True),
                            before_release=await_deadline)
    expect(first[0], "not_due")
    expect(second, "signal_late")
    expect(sql(as_worker(command("clock", "timeout", "timer"))), "resolved")
    print("PostgreSQL lock, rollback, duplicate, withdrawal, scope and clock controls passed")


def test_stale_control(migration):
    locking_clause = "\n  FOR UPDATE;"
    assert migration.count(locking_clause) == 1
    sql(migration.replace(locking_clause, ";"))
    install_worker()
    seed("unlocked")
    first, second = overlap(command("unlocked", "withdraw", "rev"),
                            command("unlocked", "signal", "reply", feedback=True))
    expect(first[0], "withdrawn")
    assert second == "resolved|v1|signal|evidence|f||"
    assert sql("SELECT resolved_kind || ':' || coalesce(withdrawal_id, 'lost') "
               "FROM bizkit_wait.waits WHERE run_id='unlocked';") == "signal:lost"
    print("Lock-removal control reproduced a stale write that erased withdrawal")


if __name__ == "__main__":
    [argument] = sys.argv[1:]
    migration = (ROOT / "deploy/execution-waits/postgres.sql").read_text()
    if argument == "--stale-control":
        assert os.environ.get("PGDATABASE") == "bizkit_wait_control_test"
        test_stale_control(migration)
    else:
        assert os.environ.get("PGDATABASE") == "bizkit_wait_test"
        sql(migration)
        replay(Path(argument))
        test_transactions()
