CREATE TEMP TABLE wait_vectors (
  kind text, input_id text, receipt_time bigint, body text, withdrawal text, dispatch text,
  op text, next_id text, correlation text, next_body text, clock bigint, verdict text,
  revision text, want_kind text, want_id text, want_time bigint, want_body text,
  want_withdrawal text, want_dispatch text
);
