defmodule StorefrontHost.Install do
  @moduledoc """
  The installer a packaged home release runs (phase C0 of ADR 2026-12-09:
  "a release installs, verifies its licence and runs with all networking
  disabled"). It reads only the install directory it is given:

    licence.json      the home's licence certificate (`licence_document/1`)
    trust.json        the vendor keys the home pins, key id to Base64
    entitlement.json  the bought release's entitlement (StorefrontCore.Receipt)
    keys.json         the seller's published keys, key id to Base64
    install.json      the home's name, release line, the package's lock and
                      the seller
    member.json       optional vendor v1 certificate naming the home as actor.
                      cooperative.json is ignored and grants no authority.

  `install/1` verifies the licence (O2) and the entitlement (S3) and
  installs the release through `StorefrontHost.Home`, then writes the home
  to `home.state` in the same directory. `run/1` restores it, runs the
  release, and records an on-site guidance grant and read (O1: the home
  reads and writes its own data). Neither opens a socket, reads the clock
  for a decision, or asks a membership service. The home's membership is
  what a `member.json` signed by a trusted vendor key grants the
  business the home is named for; with none, or a forged one, or one for
  another business, the home is lapsed. It is carried, never checked, by
  every local command (M1), so it never changes whether a release installs.

  Phase C1 across separately started processes: `suite/1` runs the C1 local
  suite (`StorefrontHost.C1`) on a fresh home built from the directory and
  returns its digest, so two installs, a member's and a lapsed one, can be
  compared from separate runs. `command/1` runs one guidance command on the
  saved home on a given day and saves it again, so an advisor grant can be
  issued, used and revoked one process at a time. The relay read is the one
  network command; here it is the call the relay would make, not a relay.
  """

  alias EntitlementCore.Owner
  alias LicenceCore.{Certificate, Trust}
  alias MembershipCore.{Cooperative, Membership}
  alias StorefrontCore.Receipt
  alias StorefrontHost.{C1, Home, MemberCert}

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
  C1: runs the local suite on a fresh home built from `dir` (licence,
  entitlement, keys and membership), without reading or writing its saved
  home. Returns the suite's results and their digest, membership aside.
  """
  @spec suite(Path.t()) :: {:ok, %{results: list(), digest: String.t()}} | {:error, term()}
  def suite(dir) do
    with {:ok, config} <- read(dir, "install.json"),
         {:ok, home} <- home(dir, config),
         {:ok, doc} <- read(dir, "licence.json"),
         {:ok, certificate} <- licence(doc),
         {:ok, entitlement} <- entitlement(dir) do
      {results, home} = C1.run(home, C1.steps(certificate, entitlement, config["lock"], @day))
      {:ok, %{results: results, digest: C1.digest(results, home)}}
    end
  end

  @doc """
  One command on the saved home in `dir`, on the day `ON` (`YYYY-MM-DD`),
  saving the home afterwards:

      ["install" | "run" | "suite", dir]
      ["grant", dir, advisor, scope, until, on]
      ["read", dir, advisor, scope, on]          on site (local)
      ["relay", dir, advisor, scope, on]         from elsewhere (network)
      ["revoke", dir, advisor, on]
      ["export", dir, on]                        the guidance ledger's entries
  """
  @spec command([String.t()]) :: {:ok, term()} | {:error, term()}
  def command([name, dir]) when name in ["install", "run", "suite"],
    do: apply(__MODULE__, String.to_existing_atom(name), [dir])

  def command(["grant", dir, advisor, scope, until, on]),
    do:
      with(
        {:ok, until} <- date(until),
        do: step(dir, :local, {:grant, advisor, scope, until}, on)
      )

  def command(["read", dir, advisor, scope, on]),
    do: step(dir, :local, {:read, advisor, scope}, on)

  def command(["relay", dir, advisor, scope, on]),
    do: step(dir, :network, {:relay_read, advisor, scope}, on)

  def command(["revoke", dir, advisor, on]), do: step(dir, :local, {:revoke, advisor}, on)

  def command(["export", dir, on]) do
    with {:ok, %{guidance: entries}} <- step(dir, :local, :export, on), do: {:ok, entries}
  end

  def command(_), do: {:error, :usage}

  defp step(dir, kind, command, on) do
    with {:ok, day} <- date(on),
         {:ok, home} <- restore(dir) do
      {result, home} = Home.run(home, {kind, command}, day)
      save!(dir, home)

      case result do
        :ok -> {:ok, :ok}
        other -> other
      end
    end
  end

  defp date(text) do
    case Date.from_iso8601(text) do
      {:ok, day} -> {:ok, day}
      _ -> {:error, :usage}
    end
  end

  @doc """
  `bin/home eval` entry: boots the release's applications, runs `command/1`,
  prints the result, and exits 0 only on success.
  """
  def main(args) do
    {:ok, _} = Application.ensure_all_started(:storefront_host)
    result = command(args)
    IO.inspect(result, label: List.first(args))
    System.halt(if match?({:ok, _}, result), do: 0, else: 1)
  end

  defp local(home, command), do: Home.run(home, {:local, command}, @day)

  defp home(dir, config) do
    with {:ok, keys} <- keys(dir, "keys.json"),
         {:ok, trust} <- keys(dir, "trust.json"),
         name when is_binary(name) and name != "" <- config["home"] do
      {:ok, Home.new(name, membership(dir, name, trust), Trust.new(trust), keys)}
    else
      _ -> {:error, :malformed_install}
    end
  end

  # What the vendor vouches for this home, or lapsed. The certificate's
  # key fingerprint binds a federating home's feed (`StorefrontHost.Peers`);
  # an installed home gates only its relay read on membership, not on a key.
  defp membership(dir, name, keys) do
    with {:ok, doc} <- read(dir, "member.json"),
         {:ok, %{actor: ^name, membership: m}} <- MemberCert.verify(doc, keys) do
      m
    else
      _ -> Cooperative.none(name)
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
         true <- Enum.all?(doc, fn {k, v} -> k != "" and is_binary(v) end),
         decoded = Map.new(doc, fn {k, v} -> {k, Base.decode64(v)} end),
         true <- Enum.all?(decoded, &match?({_, {:ok, <<_::256>>}}, &1)) do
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
      {:ok, bytes} ->
        # Old home.state cached unsigned install.json dues. Keep ownership
        # and guidance, but rederive membership under the saved licence trust.
        home = :erlang.binary_to_term(bytes, [:safe])
        {:ok, Home.adopt(home, membership(dir, home.id, home.trust.keys))}

      {:error, _} ->
        {:error, :not_installed}
    end
  end

  defp text(value) when is_binary(value) and value != "", do: value
  defp text(_), do: nil
end
