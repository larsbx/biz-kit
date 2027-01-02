defmodule SchoolOps.AssessmentGrant do
  @moduledoc false

  @max_output 1_048_576

  def open(config, grant, form), do: open(config, grant, form, 10_000)

  def open(_config, _grant, _form, ms) when ms <= 0, do: {:error, :unavailable}

  def open(config, grant, form, ms) do
    directory = Path.join(:code.priv_dir(:school_ops), "protected_assessment")
    deadline = System.monotonic_time(:millisecond) + ms

    args = [
      "-I",
      "-S",
      Path.join(directory, "watchdog.py"),
      Integer.to_string(ms),
      config.python,
      "-B",
      Path.join(directory, "tclmesh.py"),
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

    port =
      Port.open({:spawn_executable, System.find_executable("python3")}, [
        :binary,
        :exit_status,
        :use_stdio,
        {:args, args}
      ])

    try do
      collect(port, deadline, [], 0)
    after
      if Port.info(port), do: Port.close(port)
    end
  rescue
    _ in [ErlangError, ArgumentError] -> {:error, :unavailable}
  end

  defp collect(port, deadline, chunks, size) do
    remaining = max(0, deadline - System.monotonic_time(:millisecond))

    receive do
      {^port, {:data, chunk}} when size + byte_size(chunk) <= @max_output ->
        collect(port, deadline, [chunk | chunks], size + byte_size(chunk))

      {^port, {:data, _}} ->
        {:error, :unavailable}

      {^port, {:exit_status, status}} ->
        decode(chunks |> Enum.reverse() |> IO.iodata_to_binary(), status)
    after
      remaining -> {:error, :unavailable}
    end
  end

  defp decode(output, status) do
    case {output, status} do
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
  end
end
