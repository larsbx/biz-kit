-- Apply after postgres.sql. The authenticated authority provisions grant rows.
-- Grant identities and enrolled wait bindings are never reused or reassigned.
BEGIN;

CREATE TABLE bizkit_wait.consent_grants (
  home_id text NOT NULL CHECK (bizkit_wait.segment(home_id)),
  tenant_id text NOT NULL CHECK (bizkit_wait.segment(tenant_id)),
  grant_id text NOT NULL CHECK (bizkit_wait.segment(grant_id)),
  withdrawal_id text CHECK (bizkit_wait.segment(withdrawal_id)),
  PRIMARY KEY (home_id, tenant_id, grant_id)
);

ALTER TABLE bizkit_wait.waits
  ADD COLUMN consent_grant_id text,
  ADD FOREIGN KEY (home_id, tenant_id, consent_grant_id)
    REFERENCES bizkit_wait.consent_grants (home_id, tenant_id, grant_id);

-- Existing standalone rows keep their original per-wait consent behavior.
-- Only the initial insert can choose the binding used by apply's lock order.
CREATE FUNCTION bizkit_wait.freeze_grant_binding() RETURNS trigger
LANGUAGE plpgsql SET search_path = pg_catalog, bizkit_wait
AS $$
BEGIN
  IF NEW.consent_grant_id IS DISTINCT FROM OLD.consent_grant_id THEN
    RAISE EXCEPTION 'immutable wait consent grant' USING ERRCODE = '23514';
  END IF;
  RETURN NEW;
END;
$$;

CREATE TRIGGER freeze_grant_binding BEFORE UPDATE OF consent_grant_id ON bizkit_wait.waits
FOR EACH ROW EXECUTE FUNCTION bizkit_wait.freeze_grant_binding();

CREATE FUNCTION bizkit_wait.open_granted_wait(
  p_home text, p_tenant text, p_run text, p_wait text, p_grant text,
  p_revision text, p_correlation text, p_open bigint, p_deadline bigint
) RETURNS text
LANGUAGE plpgsql VOLATILE SECURITY DEFINER
SET search_path = pg_catalog, bizkit_wait, pg_temp
AS $$
DECLARE
  current_withdrawal text;
  same_definition boolean;
BEGIN
  IF current_setting('transaction_isolation') <> 'read committed' THEN
    RAISE EXCEPTION 'wait host requires READ COMMITTED' USING ERRCODE = '25000';
  END IF;

  SELECT g.withdrawal_id INTO current_withdrawal FROM bizkit_wait.consent_grants AS g
  WHERE (g.home_id, g.tenant_id, g.grant_id) = (p_home, p_tenant, p_grant)
  FOR SHARE;

  IF NOT FOUND THEN RETURN 'unknown_grant'; END IF;
  IF current_withdrawal IS NOT NULL THEN RETURN 'grant_withdrawn'; END IF;

  INSERT INTO bizkit_wait.waits (
    home_id, tenant_id, run_id, wait_id, consent_grant_id,
    workflow_revision, correlation_key, opened_at_ms, deadline_ms
  ) VALUES (
    p_home, p_tenant, p_run, p_wait, p_grant, p_revision, p_correlation, p_open, p_deadline
  ) ON CONFLICT (home_id, tenant_id, run_id, wait_id) DO NOTHING;

  IF FOUND THEN RETURN 'opened'; END IF;

  SELECT ROW(w.consent_grant_id, w.workflow_revision, w.correlation_key, w.opened_at_ms, w.deadline_ms)
         IS NOT DISTINCT FROM ROW(p_grant, p_revision, p_correlation, p_open, p_deadline)
  INTO same_definition FROM bizkit_wait.waits AS w
  WHERE (w.home_id, w.tenant_id, w.run_id, w.wait_id) = (p_home, p_tenant, p_run, p_wait);
  RETURN CASE WHEN same_definition THEN 'existing' ELSE 'wait_conflict' END;
END;
$$;

-- Grant-wide withdrawal has its own privilege and a permanent source token.
CREATE FUNCTION bizkit_wait.withdraw_grant(
  p_home text, p_tenant text, p_grant text, p_withdrawal text
) RETURNS text
LANGUAGE plpgsql VOLATILE SECURITY DEFINER
SET search_path = pg_catalog, bizkit_wait, pg_temp
AS $$
DECLARE
  current_withdrawal text;
BEGIN
  IF current_setting('transaction_isolation') <> 'read committed' THEN
    RAISE EXCEPTION 'wait host requires READ COMMITTED' USING ERRCODE = '25000';
  END IF;
  IF bizkit_wait.segment(p_withdrawal) IS DISTINCT FROM true THEN RETURN 'invalid_input'; END IF;

  SELECT g.withdrawal_id INTO current_withdrawal FROM bizkit_wait.consent_grants AS g
  WHERE (g.home_id, g.tenant_id, g.grant_id) = (p_home, p_tenant, p_grant)
  FOR UPDATE;

  IF NOT FOUND THEN RETURN 'unknown_grant'; END IF;
  IF current_withdrawal IS NOT NULL THEN
    RETURN CASE WHEN current_withdrawal = p_withdrawal THEN 'existing' ELSE 'withdrawal_conflict' END;
  END IF;

  UPDATE bizkit_wait.consent_grants AS g SET withdrawal_id = p_withdrawal
  WHERE (g.home_id, g.tenant_id, g.grant_id) = (p_home, p_tenant, p_grant);
  RETURN 'withdrawn';
END;
$$;

-- Replacing in place retains existing EXECUTE privileges and forbids bypass
-- through a separately callable copy of the original entry point.
CREATE OR REPLACE FUNCTION bizkit_wait.apply(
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
  bound_grant text;
  grant_withdrawal text;
BEGIN
  IF current_setting('transaction_isolation') <> 'read committed' THEN
    RAISE EXCEPTION 'wait host requires READ COMMITTED' USING ERRCODE = '25000';
  END IF;

  -- Read the immutable binding before taking any row lock. An absent wait
  -- returns immediately, even if a concurrent open later becomes visible.
  SELECT w.consent_grant_id INTO bound_grant FROM bizkit_wait.waits AS w
  WHERE (w.home_id, w.tenant_id, w.run_id, w.wait_id) = (p_home, p_tenant, p_run, p_wait);

  IF NOT FOUND THEN
    RETURN QUERY SELECT 'unknown_wait'::text, NULL::text, NULL::text, NULL::text,
                        false, NULL::text, NULL::text;
    RETURN;
  END IF;

  IF bound_grant IS NOT NULL THEN
    SELECT g.withdrawal_id INTO grant_withdrawal FROM bizkit_wait.consent_grants AS g
    WHERE (g.home_id, g.tenant_id, g.grant_id) = (p_home, p_tenant, bound_grant)
    FOR SHARE;

    IF NOT FOUND OR grant_withdrawal IS NOT NULL THEN
      RETURN QUERY SELECT 'grant_withdrawn'::text, NULL::text, NULL::text, NULL::text,
                          false, NULL::text, NULL::text;
      RETURN;
    END IF;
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

REVOKE ALL ON bizkit_wait.consent_grants FROM PUBLIC;
REVOKE ALL ON FUNCTION bizkit_wait.freeze_grant_binding() FROM PUBLIC;
REVOKE ALL ON FUNCTION bizkit_wait.open_granted_wait(text,text,text,text,text,text,text,bigint,bigint)
  FROM PUBLIC;
REVOKE ALL ON FUNCTION bizkit_wait.withdraw_grant(text,text,text,text) FROM PUBLIC;

COMMIT;
