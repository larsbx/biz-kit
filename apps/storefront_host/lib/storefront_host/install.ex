defmodule StorefrontHost.Install do
  @moduledoc """
  The installer a packaged home release runs (phase C0 of ADR 2026-12-09:
  "a release installs, verifies its licence and runs with all networking
  disabled"). It reads only the install directory it is given:

    licence.json      the home's licence certificate (`licence_document/1`)
    trust.json        the vendor keys the home pins, key id to Base64
    entitlement.json  the bought release's entitlement (StorefrontCore.Receipt)
    keys.json         the seller's published keys, key id to Base64
    install.json      the home's name, release line, the package's lock, the
                      seller, and its membership (paid-through day and grace)

  `install/1` verifies the licence (O2) and the entitlement (S3) and
  installs the release through `StorefrontHost.Home`, then writes the home
  to `home.state` in the same directory. `run/1` restores it, runs the
  release, and records an on-site guidance grant and read (O1: the home
  reads and writes its own data). Neither opens a socket, reads the clock
  for a decision, or asks a membership service: the membership in
  `install.json` is carried, never checked, by every local command (M1).
  """

  alias EntitlementCore.Owner
  alias LicenceCore.{Certificate, Trust}
  alias MembershipCore.Membership
  alias StorefrontCore.Receipt
  alias StorefrontHost.Home

  @schema "biz-kit.licence.v1"
  @state "home.state"
  @day ~D[2026-12-17]

  @doc "The JSON document of a licence certificate."
  @spec licence_document(Certificate.t()) :: map()
  def licence_document(%Certificate{} = c),
    do: %{
      "schema" => @schema,
      "id" => c.id,
      "licensee" => c.licensee,
      "line" => c.line,
      "issued_on" => Date.to_iso8601(c.issued_on),
      "key_id" => c.key_id,
      "signature" => Base.encode64(c.signature)
    }

  @doc "The licence certificate a JSON document describes."
  @spec licence(term()) :: {:ok, Certificate.t()} | {:error, :malformed}
  def licence(%{"schema" => @schema} = doc) do
    with [id, licensee, key_id] <- Enum.map(~w(id licensee key_id), &text(doc[&1])),
         true <- Enum.all?([id, licensee, key_id], &is_binary/1),
         line when is_integer(line) and line > 0 <- doc["line"],
         {:ok, issued_on} <- Date.from_iso8601(doc["issued_on"] || ""),
         {:ok, signature} <- Base.decode64(doc["signature"] || "") do
      {:ok,
       %Certificate{
         id: id,
         licensee: licensee,
         line: line,
         issued_on: issued_on,
         key_id: key_id,
         signature: signature
       }}
    else
      _ -> {:error, :malformed}
    end
  end

  def licence(_), do: {:error, :malformed}

  @doc "Verifies the licence and the entitlement in `dir`, installs, and saves the home."
  @spec install(Path.t()) :: {:ok, map()} | {:error, term()}
  def install(dir) do
    with {:ok, config} <- read(dir, "install.json"),
         {:ok, home} <- home(dir, config),
         :ok <- licence_ok(dir, home, config),
         {:ok, entitlement} <- entitlement(dir),
         {{:ok, _}, home} <- local(home, {:accept, entitlement}),
         {:ok, home} <- local(home, {:install, ref(entitlement), config["lock"]}) do
      save!(dir, home)

      {:ok, %{licence: :ok, installed: home.owner |> Owner.installed() |> Enum.sort()}}
    else
      {{:error, reason}, _home} -> {:error, {:install, reason}}
      error -> error
    end
  end

  @doc "Restores the home in `dir`, runs its installed release, and records a guidance grant and read."
  @spec run(Path.t()) :: {:ok, map()} | {:error, term()}
  def run(dir) do
    with {:ok, home} <- restore(dir) do
      [release | _] = home.owner |> Owner.installed() |> Enum.sort()
      {{:ok, runs}, home} = local(home, {:run, release})
      {:ok, home} = local(home, {:grant, "On-site Advisor", "ledger", Date.add(@day, 30)})
      {:ok, home} = local(home, {:read, "On-site Advisor", "ledger"})
      {{:ok, export}, home} = local(home, :export)
      save!(dir, home)
      {:ok, %{runs: runs, guidance_entries: length(export.guidance)}}
    end
  end

  @doc """
  `bin/home eval` entry: boots the release's applications, installs or runs
  `dir`, prints the result, and exits 0 only on success.
  """
  def main([command, dir]) when command in ["install", "run"] do
    {:ok, _} = Application.ensure_all_started(:storefront_host)
    result = apply(__MODULE__, String.to_existing_atom(command), [dir])
    IO.inspect(result, label: command)
    System.halt(if match?({:ok, _}, result), do: 0, else: 1)
  end

  defp local(home, command), do: Home.run(home, {:local, command}, @day)

  defp home(dir, config) do
    with {:ok, keys} <- keys(dir, "keys.json"),
         {:ok, trust} <- keys(dir, "trust.json"),
         {:ok, paid_through} <- Date.from_iso8601(config["paid_through"] || ""),
         name when is_binary(name) and name != "" <- config["home"],
         grace when is_integer(grace) and grace >= 0 <- config["grace_days"] do
      {:ok, Home.new(name, Membership.new(name, paid_through, grace), Trust.new(trust), keys)}
    else
      _ -> {:error, :malformed_install}
    end
  end

  defp licence_ok(dir, home, config) do
    with {:ok, doc} <- read(dir, "licence.json"),
         {:ok, certificate} <- licence(doc),
         {:ok, line} when is_integer(line) <- {:ok, config["line"]},
         {:ok, _} <- verified(local(home, {:verify_licence, certificate, line})) do
      :ok
    else
      {:error, reason} -> {:error, {:licence, reason}}
      _ -> {:error, {:licence, :malformed}}
    end
  end

  defp verified({:ok, home}), do: {:ok, home}
  defp verified({{:error, reason}, _home}), do: {:error, reason}

  defp entitlement(dir) do
    with {:ok, doc} <- read(dir, "entitlement.json"),
         {:ok, entitlement} <- Receipt.decode(doc) do
      {:ok, entitlement}
    else
      _ -> {:error, {:install, :malformed}}
    end
  end

  defp ref(entitlement), do: {entitlement.seller, entitlement.id}

  defp keys(dir, file) do
    with {:ok, %{} = doc} <- read(dir, file),
         decoded = Map.new(doc, fn {k, v} -> {k, Base.decode64(v)} end),
         true <- Enum.all?(decoded, &match?({_, {:ok, _}}, &1)) do
      {:ok, Map.new(decoded, fn {k, {:ok, v}} -> {k, v} end)}
    else
      _ -> {:error, :malformed_install}
    end
  end

  defp read(dir, file) do
    with {:ok, bytes} <- File.read(Path.join(dir, file)),
         {:ok, doc} <- Jason.decode(bytes) do
      {:ok, doc}
    else
      _ -> {:error, {:missing, file}}
    end
  end

  defp save!(dir, home), do: File.write!(Path.join(dir, @state), :erlang.term_to_binary(home))

  # The saved home is decoded with :safe, which refuses atoms the VM does not
  # know yet. A freshly booted release has not loaded these modules (or their
  # atoms) until first use, so they are loaded before decoding.
  @state_modules [Home, Owner, GuidanceCore.Ledger, Membership, Trust] ++
                   [EntitlementCore.Entitlement, Date, Calendar.ISO, MapSet]

  defp restore(dir) do
    Enum.each(@state_modules, &Code.ensure_loaded!/1)

    case File.read(Path.join(dir, @state)) do
      {:ok, bytes} -> {:ok, :erlang.binary_to_term(bytes, [:safe])}
      {:error, _} -> {:error, :not_installed}
    end
  end

  defp text(value) when is_binary(value) and value != "", do: value
  defp text(_), do: nil
end
