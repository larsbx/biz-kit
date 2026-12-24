defmodule TaskHost.Extensions do
  @moduledoc """
  The administrator's side of turning an extension on or off, behind `mix extension`
  (docs/architecture/2026-12-23-extension-activation.md).

  It takes from the server what runs there, what was decided and the tenant's documents.
  The text to read and the command to expect are computed here, and nothing else is signed.
  That the running code implements the document it names is the server's word.
  """

  alias CoopSubstrate.Governance.Client
  alias ProofBankCore.{Activations, Approvals}
  alias TaskHost.Specifications

  @type seen :: %{
          running: [map()],
          decided: Activations.state(),
          specifications: Approvals.state()
        }
  @type plan :: %{text: String.t(), path: String.t(), command: Activations.command()}

  @statuses %{"ENABLED" => :ENABLED, "DISABLED" => :DISABLED}

  @spec fetch(Specifications.place(), Client.signer()) :: {:ok, seen()} | {:error, term()}
  def fetch(place, signer) do
    with {:ok, specifications} <- Specifications.fetch(place, signer),
         {:ok, %{"running" => running, "decided" => decided}} <-
           Client.get_signed(url(place, ""), signer) do
      read(running, decided, specifications, place)
    else
      {:ok, _} -> {:error, :unreadable}
      error -> error
    end
  end

  defp read(running, decided, specifications, place) do
    decided =
      Map.new(decided, fn %{"status" => status, "version" => version, "release" => release} ->
        release = release(release)
        {release.id, %{status: Map.fetch!(@statuses, status), version: version, release: release}}
      end)

    {:ok,
     %{
       running: for(r <- running, do: Map.put(release(r), :switched, r["switched"] == true)),
       decided: %{{place.chapter, place.tenant} => decided},
       specifications: specifications
     }}
  rescue
    _ -> {:error, :unreadable}
  end

  defp release(%{
         "id" => id,
         "version" => version,
         "specification" => digest,
         "requires" => requires
       })
       when is_binary(id) and is_binary(version) and is_binary(digest) and is_list(requires),
       do: %{id: id, version: version, specification: digest, requires: requires}

  @doc "One line for each extension that runs or was decided on: what is on, and what is not."
  @spec list(Specifications.place(), seen()) :: [String.t()]
  def list(place, seen) do
    decided = decided(place, seen)
    running = Map.new(seen.running, &{&1.id, &1})

    for id <- Enum.sort(Map.keys(Map.merge(decided, running))),
        do: "#{state(running[id], decided[id])}  #{id}#{versions(running[id], decided[id])}"
  end

  defp state(nil, _), do: "ABSENT"
  defp state(%{switched: false}, _), do: "ALWAYS ON"

  defp state(running, %{status: :ENABLED, release: release}),
    do: if(Map.delete(running, :switched) == release, do: "ON", else: "OFF")

  defp state(_, _), do: "OFF"

  defp versions(running, decided) do
    ran = if running, do: ", running #{running.version}", else: ""

    if decided,
      do: "#{ran}, #{String.downcase("#{decided.status}")} #{decided.release.version}",
      else: ran
  end

  @doc "Taking `action` on extension `id`, as it was seen."
  @spec decide(Specifications.place(), seen(), String.t(), String.t()) ::
          {:ok, plan()} | {:error, term()}
  def decide(place, seen, id, action) do
    with {:ok, release} <- target(place, seen, id, action),
         {:ok, command} <-
           Activations.command(seen.decided, place.chapter, place.tenant, release, action),
         {:ok, text} <- text(action, place, seen, release) do
      {:ok,
       %{text: text, path: "/#{Client.segment(id)}/#{Client.segment(action)}", command: command}}
    end
  end

  defp target(place, seen, id, "disable"),
    do: found(get_in(decided(place, seen), [id, :release]))

  defp target(_place, seen, id, _) do
    running = Enum.find(seen.running, &(&1.id == id))
    found(running && Map.delete(running, :switched))
  end

  defp found(nil), do: {:error, :unknown_extension}
  defp found(release), do: {:ok, release}

  defp text("enable", place, seen, release) do
    %{specifications: state} = seen

    with {:ok, spec} <-
           Approvals.approved(state, place.chapter, place.tenant, release.specification) do
      lines = [
        "Enable #{release.id} #{release.version}.",
        "It is said to implement the approved specification " <>
          "#{spec["id"]} revision #{spec["revision"]}, #{release.specification}.",
        release.requires != [] && "It requires #{Enum.join(release.requires, ", ")}.",
        replaces(decided(place, seen)[release.id])
      ]

      {:ok, lines |> Enum.filter(& &1) |> Enum.join("\n")}
    end
  end

  defp text("disable", _place, _seen, release) do
    {:ok,
     "Disable #{release.id} #{release.version}.\n" <>
       "Where it is switched, it begins nothing new. What it says only winds down is still taken."}
  end

  defp replaces(%{status: :ENABLED, release: %{version: version}}),
    do: "It replaces #{version}, which stops being admitted at once."

  defp replaces(_), do: nil

  @doc "Signs and submits a plan the person confirmed."
  @spec sign(Specifications.place(), plan(), Client.signer()) :: {:ok, map()} | {:error, term()}
  def sign(place, plan, signer) do
    Client.sign_batch(url(place, plan.path), signer, fn cores ->
      match?([_], cores) and
        Enum.all?(cores, fn core ->
          {core["type"], core["payload"]} == plan.command and core["chapter_id"] == place.chapter
        end)
    end)
  end

  defp decided(place, seen), do: Activations.all(seen.decided, place.chapter, place.tenant)

  defp url(place, path) do
    "#{place.base}/api/v1/chapters/#{Client.segment(place.chapter)}" <>
      "/tenants/#{Client.segment(place.tenant)}/extensions" <> path
  end
end
