defmodule ScfHost.ReleaseTasksTest do
  @moduledoc "Local first-run setup: keys, genesis, book, grant and env file, then a real sign-in."
  use CoopSubstrate.LogCase, async: false
  import Plug.Test
  alias CoopSubstrate.{Log, ProcurementTestClock, Scf}
  alias ScfHost.ReleaseTasks

  @now 1_800_000_000_000

  setup do
    ProcurementTestClock.set(@now)
    dir = Path.join(System.tmp_dir!(), "scf-setup-#{System.unique_integer([:positive])}")
    on_exit(fn -> File.rm_rf!(dir) end)

    opts = %{
      data_dir: dir,
      chapter_id: "local",
      entity_id: "sarl-atlas",
      accountant_id: "comptable",
      first_year: 2026,
      grant_days: 365,
      port: 4090,
      clay_dir: Path.join(dir, "SCF"),
      helper_dir: Path.join(dir, "apps/bin"),
      passthrough: %{"EVENTSTORE_DATABASE" => "scf_eventstore"}
    }

    {:ok, opts: opts}
  end

  test "first run creates local keys, the book, the grant and a private env file", %{opts: opts} do
    assert {:ok, %{console_token: token, api_token: api, env_path: path}} =
             ReleaseTasks.setup(opts)

    assert byte_size(token) >= 43 and byte_size(api) >= 43

    assert %File.Stat{mode: mode} = File.stat!(path)
    assert Bitwise.band(mode, 0o777) == 0o600

    assert Bitwise.band(File.stat!(Path.join(opts.data_dir, "keys/governance.seed")).mode, 0o777) ==
             0o600

    assert Bitwise.band(File.stat!(opts.data_dir).mode, 0o777) == 0o700

    env = ReleaseTasks.read_env(path)
    assert env["SCF_ENABLED"] == "true" and env["SCF_ENTITY"] == "sarl-atlas"
    assert env["SCF_DATA_DIR"] == opts.data_dir and env["EVENTSTORE_DATABASE"] == "scf_eventstore"
    assert env["SCF_LOGIN_SHA256"] == Base.encode16(:crypto.hash(:sha256, token), case: :lower)
    refute File.read!(path) =~ token

    s = Scf.state(Log.gate())
    assert %{first_year: 2026} = s.books[{"local", "sarl-atlas"}]
    assert %{active: true, version: 1} = s.grants[{"local", "sarl-atlas", "comptable"}]

    # The env file is exactly what the console needs: sign in with the token.
    Application.put_env(:scf_host, :settings, ScfHost.Auth.from_env!(env))

    form =
      ScfHost.Web.call(conn(:get, "/login") |> Map.put(:scheme, :https), ScfHost.Web.init([]))

    [_, csrf] = Regex.run(~r/name="_csrf_token" value="([^"]+)"/, form.resp_body)
    Plug.CSRFProtection.delete_csrf_token()

    signed_in =
      conn(:post, "/login", %{"token" => token, "_csrf_token" => csrf})
      |> Map.put(:scheme, :https)
      |> recycle_cookies(form)
      |> ScfHost.Web.call(ScfHost.Web.init([]))

    assert signed_in.status == 303
    assert Plug.Conn.get_resp_header(signed_in, "location") == ["/journal"]
  end

  test "a rerun appends nothing, keeps the tokens and never prints them again", %{opts: opts} do
    {:ok, first} = ReleaseTasks.setup(opts)
    head = Log.head()
    before = File.read!(first.env_path)

    assert {:ok, second} = ReleaseTasks.setup(opts)
    refute Map.has_key?(second, :console_token)
    assert Log.head() == head
    assert File.read!(first.env_path) == before
  end

  test "lost tokens are recovered by rotation: new digests, same ledger, same keys", %{opts: opts} do
    {:ok, first} = ReleaseTasks.setup(opts)
    before = ReleaseTasks.read_env(first.env_path)
    head = Log.head()

    assert {:ok, %{console_token: token, api_token: api}} =
             ReleaseTasks.setup(Map.put(opts, :rotate_tokens, true))

    assert token != first.console_token and api != first.api_token
    after_ = ReleaseTasks.read_env(first.env_path)
    assert after_["SCF_LOGIN_SHA256"] == Base.encode16(:crypto.hash(:sha256, token), case: :lower)
    assert after_["SCF_API_SHA256"] == Base.encode16(:crypto.hash(:sha256, api), case: :lower)

    assert Map.drop(after_, ~w(SCF_LOGIN_SHA256 SCF_API_SHA256)) ==
             Map.drop(before, ~w(SCF_LOGIN_SHA256 SCF_API_SHA256))

    assert Log.head() == head
  end

  test "an authenticator is enrolled on request, kept by reruns and replaced by re-enrolling",
       %{opts: opts} do
    {:ok, first} = ReleaseTasks.setup(opts)
    refute ReleaseTasks.read_env(first.env_path)["SCF_TOTP_SECRET"]
    head = Log.head()

    assert {:ok, %{totp_secret: b32, totp_uri: uri} = enrolled} =
             ReleaseTasks.setup(Map.put(opts, :enroll_totp, true))

    refute Map.has_key?(enrolled, :console_token)
    assert uri =~ "otpauth://totp/SCF:sarl-atlas?" and uri =~ "issuer=SCF"
    env = ReleaseTasks.read_env(first.env_path)
    assert env["SCF_TOTP_SECRET"] == b32
    assert ScfHost.Auth.from_env!(env).totp_secret == Base.decode32!(b32, padding: false)

    assert {:ok, rerun} = ReleaseTasks.setup(opts)
    refute Map.has_key?(rerun, :totp_secret)
    assert ReleaseTasks.read_env(first.env_path) == env

    assert {:ok, %{totp_secret: other}} = ReleaseTasks.setup(Map.put(opts, :enroll_totp, true))
    assert other != b32
    assert Log.head() == head
  end

  test "a chapter governed by another key is never adopted", %{opts: opts} do
    other = new_member("governance", "someone-else")

    {:ok, [_]} =
      Log.append(
        signed_event(
          other,
          "RoleKeyDeclared",
          %{
            "role" => "governance",
            "key_id" => "someone-else",
            "pubkey" => {:bytes, other.signer.pubkey}
          },
          chapter_id: "local",
          timestamp_ms: @now
        )
      )

    head = Log.head()
    assert {:error, :chapter_governed_by_another_key} = ReleaseTasks.setup(opts)
    assert Log.head() == head
    refute File.exists?(Path.join(opts.data_dir, "scf.env"))
  end

  test "an expired grant is renewed under the same key and the env file follows", %{opts: opts} do
    {:ok, first} = ReleaseTasks.setup(%{opts | grant_days: 1})
    login = ReleaseTasks.read_env(first.env_path)["SCF_LOGIN_SHA256"]
    ProcurementTestClock.set(@now + 2 * 86_400_000)

    assert {:ok, _} = ReleaseTasks.setup(opts)

    assert %{active: true, version: 2} =
             Scf.state(Log.gate()).grants[{"local", "sarl-atlas", "comptable"}]

    env = ReleaseTasks.read_env(first.env_path)
    assert env["SCF_GRANT_VERSION"] == "2"
    assert env["SCF_LOGIN_SHA256"] == login
  end

  test "a corrupt seed file is refused before anything is appended", %{opts: opts} do
    path = Path.join(opts.data_dir, "keys/governance.seed")
    File.mkdir_p!(Path.dirname(path))
    File.write!(path, "not-hex")
    head = Log.head()
    assert {:error, {:invalid_seed_file, ^path}} = ReleaseTasks.setup(opts)
    File.write!(path, String.duplicate("ab", 16))
    assert {:error, {:invalid_seed_file, ^path}} = ReleaseTasks.setup(opts)
    assert Log.head() == head
  end

  test "settings survive shell quoting; an unwritable one is refused before any append", %{
    opts: opts
  } do
    password = "pa'ss $HOME `x` \\ end"
    opts = put_in(opts.passthrough["EVENTSTORE_PASSWORD"], password)
    assert {:ok, %{env_path: path}} = ReleaseTasks.setup(opts)
    assert ReleaseTasks.read_env(path)["EVENTSTORE_PASSWORD"] == password

    {sourced, 0} =
      System.cmd("bash", ["-c", ~S(set -a; . "$1"; printf %s "$EVENTSTORE_PASSWORD"), "_", path])

    assert sourced == password

    fresh = %{opts | data_dir: opts.data_dir <> "-2", chapter_id: "other"}
    head = Log.head()

    assert {:error, {:invalid_setting, "EVENTSTORE_PASSWORD"}} =
             ReleaseTasks.setup(put_in(fresh.passthrough["EVENTSTORE_PASSWORD"], "a\nb"))

    assert Log.head() == head
    File.rm_rf!(fresh.data_dir)
  end

  test "the HTML Clay view: a helper token, a relay helper and a view created once", %{opts: opts} do
    assert {:ok, %{clay_view: view}} = ReleaseTasks.setup(opts)
    assert view == Path.join(opts.clay_dir, "scf.htmlclay")

    header = Path.join(opts.data_dir, "clay/helper.header")
    assert Bitwise.band(File.stat!(header).mode, 0o777) == 0o600
    "authorization: Bearer " <> token = String.trim(File.read!(header))
    env = ReleaseTasks.read_env(Path.join(opts.data_dir, "scf.env"))
    assert env["SCF_CLAY_SHA256"] == Base.encode16(:crypto.hash(:sha256, token), case: :lower)
    assert ScfHost.Auth.from_env!(env).clay_digest == :crypto.hash(:sha256, token)

    # The helper holds no secret, reads the header file, and talks only to this machine.
    # It lives in a program folder, never beside the document: HTML Clay warns that a
    # program in a document's own folder could have come with a downloaded document.
    helper = Path.join(opts.helper_dir, "scf-assistant")
    refute File.exists?(Path.join(opts.clay_dir, "scf-assistant"))
    script = File.read!(helper)
    assert Bitwise.band(File.stat!(helper).mode, 0o777) == 0o755
    refute script =~ token
    assert script =~ header and script =~ "http://127.0.0.1:4090/clay/wire"

    # The view declares its helper, saves only its layout, and loads ClayJS with wire + sync.
    page = File.read!(view)
    assert page =~ ~s(<meta name="htmlclay-helper" content="scf-assistant")
    assert page =~ ~s(data-program-folder="#{opts.helper_dir}" data-program-file="scf-assistant")
    # wire only: HTML Clay turns live sync off for a document that runs programs.
    assert page =~ "https://clayjs.com/v1/clay.js?plugins=wire\""
    assert page =~ ~s(opens-in="edit")
    [_, json] = Regex.run(~r{<pre id="scf-layout"[^>]*>(.*?)</pre>}s, page)
    # The page reads it through textContent, which decodes the HTML escaping.
    decoded =
      Enum.reduce(
        [{"&quot;", "\""}, {"&#39;", "'"}, {"&lt;", "<"}, {"&gt;", ">"}, {"&amp;", "&"}],
        json,
        fn {e, c}, acc ->
          String.replace(acc, e, c)
        end
      )

    assert {:ok, _} = ScfHost.Layout.validate(Jason.decode!(decoded))
    refute page =~ "innerHTML"

    # A rerun keeps the token and never overwrites the accountant's view.
    File.write!(view, "my layout")
    assert {:ok, _} = ReleaseTasks.setup(opts)
    assert File.read!(view) == "my layout"
    assert File.read!(header) =~ token
  end

  test "the relay helper turns an unreachable host into a wire error record", %{opts: opts} do
    {:ok, _} = ReleaseTasks.setup(%{opts | port: 1})
    helper = Path.join(opts.helper_dir, "scf-assistant")

    {out, 0} =
      System.cmd("sh", ["-c", ~s(printf '%s' '{"type":"wire/describe"}' | "$1"), "_", helper])

    assert %{"type" => "error", "code" => "host_unavailable"} = Jason.decode!(String.trim(out))
    assert length(String.split(String.trim(out), "\n")) == 1
  end
end
