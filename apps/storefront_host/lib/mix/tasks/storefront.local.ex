defmodule Mix.Tasks.Storefront.Local do
  @shortdoc "Runs one command on an installed home (phase C1)"
  @moduledoc """
  One command on the home installed in `DIR` (`StorefrontHost.Install`),
  each call its own process; the home is restored from `DIR` and saved back.

      mix storefront.local demo-files DIR
      mix storefront.local demo-member DIR PAID_THROUGH
      mix storefront.local install DIR
      mix storefront.local suite DIR
      mix storefront.local grant DIR ADVISOR SCOPE UNTIL ON
      mix storefront.local read DIR ADVISOR SCOPE ON
      mix storefront.local relay DIR ADVISOR SCOPE ON
      mix storefront.local revoke DIR ADVISOR ON
      mix storefront.local export DIR ON

  `demo-files` writes a demo install directory (`StorefrontHost.Demo.install_files/1`)
  whose membership has lapsed; `demo-member` gives it a demo cooperative
  certificate paid through `PAID_THROUGH` (`Demo.member_file/2`). `suite` prints `digest HEX`, the C1 local
  suite's digest, membership aside. Days are `YYYY-MM-DD`. Exits non-zero,
  naming the reason, on a refusal.
  """
  use Mix.Task

  alias StorefrontHost.{Demo, Install}

  @impl true
  def run(["demo-files", dir]) do
    Mix.Task.run("app.start")
    File.mkdir_p!(dir)
    Demo.install_files(dir)
    Mix.shell().info("ok")
  end

  def run(["demo-member", dir, paid_through]) do
    Mix.Task.run("app.start")
    Demo.member_file(dir, Date.from_iso8601!(paid_through))
    Mix.shell().info("ok")
  end

  def run(args) do
    Mix.Task.run("app.start")

    case Install.command(args) do
      {:ok, %{digest: digest}} -> Mix.shell().info("digest #{digest}")
      {:ok, value} -> Mix.shell().info("ok: #{inspect(value)}")
      {:error, :usage} -> Mix.raise("usage: see mix help storefront.local")
      {:error, reason} -> Mix.raise("refused: #{inspect(reason)}")
    end
  end
end
