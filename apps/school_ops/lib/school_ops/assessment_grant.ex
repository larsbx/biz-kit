defmodule SchoolOps.AssessmentGrant do
  @moduledoc false

  def open(config, grant, form) do
    script = Path.join(:code.priv_dir(:school_ops), "protected_assessment/tclmesh.py")

    args = [
      "-B",
      script,
      config.backend,
      config.ledger,
      config.deployment,
      config.signing_key,
      config.verification_key,
      config.product_key,
      grant.id,
      grant.holder,
      Integer.to_string(grant.expires_at),
      form.artifact,
      form.digest
    ]

    case System.cmd(config.python, args, stderr_to_stdout: true) do
      {"EXPIRED\n", 1} ->
        {:error, :expired}

      {"ok " <> encoded, 0} ->
        case Base.decode64(String.trim_trailing(encoded, "\n")) do
          {:ok, questions} -> {:ok, questions}
          :error -> {:error, :unavailable}
        end

      _ ->
        {:error, :unavailable}
    end
  rescue
    _ in ErlangError -> {:error, :unavailable}
  end
end
