defmodule GuidanceCore.Ledger do
  @moduledoc """
  One member's guidance ledger: the advisors' grants and an append-only
  record of every grant, refused grant, revocation and read attempt (A1-A7).

  A grant names one advisor, one scope and a term: it admits reads of that
  scope from the day it is given until the day before `until`. A new grant to
  an advisor replaces the previous one. Only the member grants (A6) and
  revokes; a revocation takes effect at once (A4).
  """

  @enforce_keys [:member]
  defstruct member: nil, grants: %{}, entries: []

  @type grant :: %{scope: String.t(), from: Date.t(), until: Date.t()}
  @type entry :: %{
          kind: :grant | :revoke | :read,
          by: String.t(),
          advisor: String.t(),
          scope: String.t() | nil,
          ok: boolean(),
          on: Date.t()
        }
  @type t :: %__MODULE__{member: String.t(), grants: %{String.t() => grant()}, entries: [entry()]}

  defguardp text?(v) when is_binary(v) and v != ""

  @spec new(String.t()) :: t()
  def new(member) when text?(member), do: %__MODULE__{member: member}

  @doc "The live and lapsed grants, by advisor."
  def grants(%__MODULE__{grants: grants}), do: grants

  @doc "The ledger's entries, oldest first (A5)."
  def entries(%__MODULE__{entries: entries}), do: Enum.reverse(entries)

  @doc """
  A6: `by` grants `advisor` reads of `scope` from `today` until the day
  before `until`. Only the member may; a refusal is recorded too (A5).
  """
  @spec grant(t(), String.t(), String.t(), String.t(), Date.t(), Date.t()) ::
          {:ok, t()} | {:error, :not_grantor, t()} | {:error, :invalid}
  def grant(%__MODULE__{} = l, by, advisor, scope, %Date{} = today, %Date{} = until)
      when text?(by) and text?(advisor) and text?(scope) do
    if Date.compare(until, today) == :gt and advisor != l.member do
      ok = by == l.member
      l = record(l, :grant, by, advisor, scope, ok, today)

      if ok,
        do: {:ok, put_in(l.grants[advisor], %{scope: scope, from: today, until: until})},
        else: {:error, :not_grantor, l}
    else
      {:error, :invalid}
    end
  end

  def grant(%__MODULE__{}, _by, _advisor, _scope, _today, _until), do: {:error, :invalid}

  @doc "A4: the member revokes `advisor`'s grant, at once; recorded either way (A5)."
  @spec revoke(t(), String.t(), Date.t()) :: t()
  def revoke(%__MODULE__{} = l, advisor, %Date{} = today) when text?(advisor) do
    {grant, grants} = Map.pop(l.grants, advisor)
    l = record(l, :revoke, l.member, advisor, grant && grant.scope, grant != nil, today)
    %{l | grants: grants}
  end

  @doc "A1-A3, A7: whether `advisor` may read `scope` on `today`. Records nothing."
  @spec admits?(t(), String.t(), String.t(), Date.t()) :: boolean()
  def admits?(%__MODULE__{} = l, advisor, scope, %Date{} = today),
    do: refusal(l, advisor, scope, today) == nil

  @doc "A read attempt by `advisor` of `scope` on `today`, recorded either way (A5)."
  @spec read(t(), String.t(), String.t(), Date.t()) ::
          {:ok, t()} | {:error, :no_grant | :scope | :not_started | :expired, t()}
  def read(%__MODULE__{} = l, advisor, scope, %Date{} = today)
      when text?(advisor) and text?(scope) do
    reason = refusal(l, advisor, scope, today)
    l = record(l, :read, advisor, advisor, scope, reason == nil, today)
    if reason, do: {:error, reason, l}, else: {:ok, l}
  end

  defp refusal(l, advisor, scope, today) do
    case l.grants do
      %{^advisor => %{scope: ^scope, from: from, until: until}} ->
        cond do
          Date.compare(today, from) == :lt -> :not_started
          Date.compare(today, until) == :lt -> nil
          true -> :expired
        end

      %{^advisor => _} ->
        :scope

      _ ->
        :no_grant
    end
  end

  defp record(l, kind, by, advisor, scope, ok, on),
    do: %{
      l
      | entries: [
          %{kind: kind, by: by, advisor: advisor, scope: scope, ok: ok, on: on} | l.entries
        ]
    }
end
