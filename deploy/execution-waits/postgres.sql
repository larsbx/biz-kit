-- Operational wait storage, applied explicitly by the host.
-- Authenticated domain admission and provider dispatch remain caller duties.
BEGIN;

CREATE SCHEMA bizkit_wait;
REVOKE ALL ON SCHEMA bizkit_wait FROM PUBLIC;

CREATE FUNCTION bizkit_wait.segment(value text) RETURNS boolean
LANGUAGE sql IMMUTABLE STRICT PARALLEL SAFE
AS $$ SELECT value COLLATE "C" ~ '^[A-Za-z0-9][A-Za-z0-9_.-]{0,127}$' $$;

CREATE TABLE bizkit_wait.waits (
  home_id text NOT NULL CHECK (bizkit_wait.segment(home_id)),
  tenant_id text NOT NULL CHECK (bizkit_wait.segment(tenant_id)),
  run_id text NOT NULL CHECK (bizkit_wait.segment(run_id)),
  wait_id text NOT NULL CHECK (bizkit_wait.segment(wait_id)),
  workflow_revision text NOT NULL CHECK (bizkit_wait.segment(workflow_revision)),
  correlation_key text NOT NULL CHECK (bizkit_wait.segment(correlation_key)),
  opened_at_ms bigint NOT NULL CHECK (opened_at_ms >= 0),
  deadline_ms bigint NOT NULL CHECK (deadline_ms > opened_at_ms),

  resolved_kind text,
  resolved_input_id text CHECK (bizkit_wait.segment(resolved_input_id)),
  resolved_at_ms bigint,
  progress_ref text CHECK (bizkit_wait.segment(progress_ref)),
  withdrawal_id text CHECK (bizkit_wait.segment(withdrawal_id)),
  dispatch_id text CHECK (bizkit_wait.segment(dispatch_id)),

  PRIMARY KEY (home_id, tenant_id, run_id, wait_id),
  CHECK (num_nonnulls(resolved_kind, resolved_input_id, resolved_at_ms) IN (0, 3)),
  CHECK (resolved_kind IS NULL OR resolved_at_ms >= opened_at_ms),
  CHECK (resolved_kind IS NULL OR resolved_kind IN ('signal', 'timeout', 'cancel')),
  CHECK ((resolved_kind IS NOT DISTINCT FROM 'signal') = (progress_ref IS NOT NULL)),
  CHECK (resolved_kind IS DISTINCT FROM 'signal' OR resolved_at_ms < deadline_ms),
  CHECK (resolved_kind IS DISTINCT FROM 'timeout' OR resolved_at_ms >= deadline_ms),
  CHECK (withdrawal_id IS NULL OR resolved_kind IS NOT NULL),
  CHECK (resolved_kind IS DISTINCT FROM 'cancel' OR
         resolved_input_id IS NOT DISTINCT FROM withdrawal_id),
  CHECK (dispatch_id IS NULL OR resolved_kind IS NOT DISTINCT FROM 'timeout')
);

-- This pure decision is also called by the finite Lean-to-SQL replay.
CREATE FUNCTION bizkit_wait.decide(
  r bizkit_wait.waits, op text, input_id text, correlation text, receipt_ref text, now_ms bigint
) RETURNS TABLE (next_row bizkit_wait.waits, verdict text)
LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog, bizkit_wait
AS $$
BEGIN
  next_row := r;
  IF now_ms IS NULL OR now_ms < 0 OR bizkit_wait.segment(input_id) IS DISTINCT FROM true
     OR op IS NULL OR op NOT IN ('signal', 'timeout', 'withdraw', 'dispatch')
     OR (op = 'signal' AND (bizkit_wait.segment(correlation) IS DISTINCT FROM true
                           OR bizkit_wait.segment(receipt_ref) IS DISTINCT FROM true))
     OR (op <> 'signal' AND (correlation IS NOT NULL OR receipt_ref IS NOT NULL)) THEN
    verdict := 'invalid_input';
  ELSIF op = 'withdraw' AND r.withdrawal_id IS NOT NULL THEN
    verdict := CASE WHEN input_id = r.withdrawal_id THEN 'existing' ELSE 'consent_withdrawn' END;
  ELSIF r.withdrawal_id IS NOT NULL THEN
    verdict := 'consent_withdrawn';
  ELSIF op = 'signal' AND correlation IS DISTINCT FROM r.correlation_key THEN
    verdict := 'correlation_mismatch';
  ELSIF op = 'withdraw' THEN
    IF r.resolved_kind IS NULL AND now_ms < r.opened_at_ms THEN
      verdict := 'not_open';
    ELSE
      next_row.withdrawal_id := input_id;
      IF r.resolved_kind IS NULL THEN
        next_row.resolved_kind := 'cancel';
        next_row.resolved_input_id := input_id;
        next_row.resolved_at_ms := now_ms;
      END IF;
      verdict := 'withdrawn';
    END IF;
  ELSIF op = 'dispatch' THEN
    IF r.dispatch_id IS NOT NULL THEN
      verdict := CASE WHEN r.dispatch_id = input_id THEN 'existing' ELSE 'already_dispatched' END;
    ELSIF r.resolved_kind IS DISTINCT FROM 'timeout' THEN
      verdict := 'no_pending_reminder';
    ELSE
      next_row.dispatch_id := input_id;
      verdict := 'dispatch_admitted';
    END IF;
  ELSIF r.resolved_kind IS NOT NULL THEN
    IF r.resolved_input_id = input_id THEN
      verdict := CASE WHEN r.resolved_kind = op AND r.progress_ref IS NOT DISTINCT FROM receipt_ref
                      THEN 'existing' ELSE 'input_conflict' END;
    ELSE
      verdict := 'already_resolved';
    END IF;
  ELSIF now_ms < r.opened_at_ms THEN
    verdict := 'not_open';
  ELSIF op = 'signal' AND now_ms >= r.deadline_ms THEN
    verdict := 'signal_late';
  ELSIF op = 'timeout' AND now_ms < r.deadline_ms THEN
    verdict := 'not_due';
  ELSE
    next_row.resolved_kind := op;
    next_row.resolved_input_id := input_id;
    next_row.resolved_at_ms := now_ms;
    next_row.progress_ref := receipt_ref;
    verdict := 'resolved';
  END IF;
  RETURN NEXT;
END;
$$;

-- A host exposes a result only after committing its transaction. The matching
-- row is locked before current consent or time is used. Its key is immutable.
-- Grant this entry point to the trusted host without granting table writes.
CREATE FUNCTION bizkit_wait.apply(
  p_home text, p_tenant text, p_run text, p_wait text,
  p_op text, p_input_id text, p_correlation text DEFAULT NULL, p_receipt_ref text DEFAULT NULL
) RETURNS TABLE (
  verdict text, workflow_revision text, resolution text, progress_ref text,
  pending_reminder boolean, withdrawal_id text, dispatch_id text
)
LANGUAGE plpgsql VOLATILE SECURITY DEFINER
SET search_path = pg_catalog, bizkit_wait, pg_temp
AS $$
DECLARE
  old_row bizkit_wait.waits;
  new_row bizkit_wait.waits;
  decision record;
  locked_time bigint;
BEGIN
  IF current_setting('transaction_isolation') <> 'read committed' THEN
    RAISE EXCEPTION 'wait host requires READ COMMITTED' USING ERRCODE = '25000';
  END IF;

  SELECT w.* INTO old_row FROM bizkit_wait.waits AS w
  WHERE (w.home_id, w.tenant_id, w.run_id, w.wait_id) = (p_home, p_tenant, p_run, p_wait)
  FOR UPDATE;

  IF NOT FOUND THEN
    RETURN QUERY SELECT 'unknown_wait'::text, NULL::text, NULL::text, NULL::text,
                        false, NULL::text, NULL::text;
    RETURN;
  END IF;

  locked_time := floor(extract(epoch FROM clock_timestamp()) * 1000)::bigint;
  SELECT d.* INTO STRICT decision
    FROM bizkit_wait.decide(old_row, p_op, p_input_id, p_correlation, p_receipt_ref, locked_time) AS d;
  new_row := decision.next_row;
  verdict := decision.verdict;

  IF new_row IS DISTINCT FROM old_row THEN
    UPDATE bizkit_wait.waits AS w SET
      resolved_kind = new_row.resolved_kind,
      resolved_input_id = new_row.resolved_input_id,
      resolved_at_ms = new_row.resolved_at_ms,
      progress_ref = new_row.progress_ref,
      withdrawal_id = new_row.withdrawal_id,
      dispatch_id = new_row.dispatch_id
    WHERE (w.home_id, w.tenant_id, w.run_id, w.wait_id) = (p_home, p_tenant, p_run, p_wait);
    IF NOT FOUND THEN
      RAISE EXCEPTION 'locked wait missing' USING ERRCODE = '40001';
    END IF;
  END IF;

  RETURN QUERY SELECT verdict, new_row.workflow_revision, new_row.resolved_kind, new_row.progress_ref,
    (new_row.resolved_kind IS NOT DISTINCT FROM 'timeout'
      AND new_row.withdrawal_id IS NULL AND new_row.dispatch_id IS NULL),
    new_row.withdrawal_id, new_row.dispatch_id;
END;
$$;

REVOKE ALL ON ALL TABLES IN SCHEMA bizkit_wait FROM PUBLIC;
REVOKE ALL ON ALL FUNCTIONS IN SCHEMA bizkit_wait FROM PUBLIC;
COMMIT;
