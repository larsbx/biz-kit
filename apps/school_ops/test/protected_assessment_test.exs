defmodule SchoolOps.ProtectedAssessmentTest do
  use ExUnit.Case, async: false

  alias BizKit.Identity.{Principal, Sessions}
  alias SchoolOps.{AssessmentSocket, ProtectedAssessment}

  @moduletag :tclmesh_assessment
  @fixtures Path.join(__DIR__, "fixtures/protected_assessment")
  @scope {"synthetic-class", "A-MATH-001-02", "PV2"}
  @origin "https://school.example.test"

  setup context do
    directory = context.tmp_dir
    File.chmod!(directory, 0o700)
    backend = System.fetch_env!("TCLMESH_ASSESSMENT_BACKEND")
    python = System.get_env("TCLMESH_ASSESSMENT_PYTHON") || System.find_executable("python3")
    form_ids = ["pv2-a", "pv2-b"]
    sources = Enum.map(form_ids, &Path.join(@fixtures, &1 <> ".txt"))

    {output, status} =
      System.cmd(python, ["-B", Path.join(@fixtures, "seal.py"), backend, directory | sources])

    assert status == 0, output

    forms =
      for {id, source} <- Enum.zip(form_ids, sources), into: %{} do
        digest = :sha256 |> :crypto.hash(File.read!(source)) |> Base.encode16(case: :lower)
        {id, %{scope: @scope, digest: digest, artifact: Path.join(directory, id <> ".sealed")}}
      end

    forms = Map.put(forms, "relabelled-a", forms["pv2-a"])
    {learner, learner_session} = identity("learner")
    {_outsider, outsider_session} = identity("outsider")
    {teacher, teacher_session} = identity("teacher")

    admit = fn
      ^teacher, action, %{scope: @scope, learner: ^learner}
      when action in [:assign, :retest, :review] ->
        {:ok, "synthetic-teacher-approval"}

      _, _, _ ->
        {:error, :no_school_grant}
    end

    opts = [
      private_store: Path.join(directory, "private.dets"),
      forms: forms,
      admit: admit,
      tclmesh: %{
        python: python,
        backend: backend,
        ledger: Path.join(directory, "tclmesh.sqlite3"),
        deployment: "synthetic-school",
        signing_key: Path.join(directory, "school.key"),
        verification_key: Path.join(directory, "school.pub"),
        product_key: Path.join(directory, "product.key")
      }
    ]

    %{
      server: start_supervised!({ProtectedAssessment, opts}),
      opts: opts,
      learner: learner,
      learner_session: learner_session,
      outsider_session: outsider_session,
      teacher_session: teacher_session
    }
  end

  @tag :tmp_dir
  test "a multi-day start window still permits only one initial assignment", c do
    now = System.system_time(:second)
    scheduled = %{opens_at: now + 86_400, latest_start: now + 604_800, ends_at: now + 608_400}
    %{assignment: scheduled_id} = assign(c, scheduled)

    assert {:ok, %{status: :assigned}} =
             ProtectedAssessment.status(c.server, c.learner_session, scheduled_id)

    assert {:error, :already_assigned} =
             ProtectedAssessment.assign(
               c.server,
               c.teacher_session,
               c.learner,
               "pv2-a",
               scheduled
             )
  end

  @tag :tmp_dir
  test "only the assigned learner can start in the window, which expires at the boundary", c do
    now = System.system_time(:second)
    window = %{opens_at: now + 2, latest_start: now + 4, ends_at: now + 12}
    %{assignment: id, attempt: attempt} = assign(c, window)

    assert {:error, :forbidden} =
             ProtectedAssessment.start(c.server, c.outsider_session, id, attempt)

    assert {:error, :not_open} =
             ProtectedAssessment.start(c.server, c.learner_session, id, attempt)

    wait_until(window.latest_start)

    assert {:error, :expired} =
             ProtectedAssessment.start(c.server, c.learner_session, id, attempt)

    assert {:ok, %{status: :expired}} =
             ProtectedAssessment.status(c.server, c.learner_session, id)

    assert {:error, :closed} = ProtectedAssessment.start(c.server, c.learner_session, id, attempt)
  end

  @tag :tmp_dir
  test "losing a real WebSocket closes the form and only a scoped teacher can issue a fresh one",
       c do
    %{assignment: id, attempt: attempt} = assign(c, window())

    port = serve(c, id, attempt)
    {socket, pending} = connect(port)
    {opened, _pending} = read_json(socket, pending)

    assert %{"type" => "started", "questions" => "Grade 2 place value, synthetic form A" <> _} =
             opened

    :ok = send_json(socket, %{action: "save", answers: "Four tens and seven ones"})
    assert {%{"type" => "saved"}, _} = read_json(socket, <<>>)

    assert {:error, :attempt_not_replaceable} =
             ProtectedAssessment.retest(
               c.server,
               c.teacher_session,
               id,
               attempt,
               "pv2-b",
               window()
             )

    :ok = :gen_tcp.close(socket)
    assert_status(c, id, :disconnected)
    {reconnect, pending} = connect(port)
    assert {%{"type" => "refused", "reason" => "closed"}, _} = read_json(reconnect, pending)
    :gen_tcp.close(reconnect)

    assert {:error, :forbidden} =
             ProtectedAssessment.retest(
               c.server,
               c.learner_session,
               id,
               attempt,
               "pv2-b",
               window()
             )

    assert {:error, :forbidden} =
             ProtectedAssessment.retest(
               c.server,
               c.outsider_session,
               id,
               attempt,
               "pv2-b",
               window()
             )

    assert {:error, :form_already_used} =
             ProtectedAssessment.retest(
               c.server,
               c.teacher_session,
               id,
               attempt,
               "relabelled-a",
               window()
             )

    assert {:ok, %{attempt: next}} =
             ProtectedAssessment.retest(
               c.server,
               c.teacher_session,
               id,
               attempt,
               "pv2-b",
               window()
             )

    assert next != attempt

    assert {:error, :attempt_not_replaceable} =
             ProtectedAssessment.retest(
               c.server,
               c.teacher_session,
               id,
               attempt,
               "pv2-b",
               window()
             )

    assert {:ok, %{status: :disconnected, answers: "Four tens and seven ones"}} =
             ProtectedAssessment.review(c.server, c.teacher_session, id, attempt)

    assert {:error, :forbidden} =
             ProtectedAssessment.review(c.server, c.learner_session, id, attempt)

    assert {:ok, %{questions: "Grade 2 place value, synthetic form B" <> _}} =
             ProtectedAssessment.start(c.server, c.learner_session, id, next)

    assert :ok = ProtectedAssessment.submit(c.server, id, next, "Six tens and two ones")

    assert {:error, :closed} =
             ProtectedAssessment.submit(c.server, id, next, "Duplicate submission")

    assert {:error, :closed} = ProtectedAssessment.start(c.server, c.learner_session, id, next)
  end

  @tag :tmp_dir
  test "disconnect ownership, time expiry, and restart are terminal", c do
    ending = System.system_time(:second) + 4

    %{assignment: id, attempt: attempt} =
      assign(c, %{opens_at: ending - 5, latest_start: ending - 1, ends_at: ending})

    assert {:ok, %{questions: _}} =
             ProtectedAssessment.start(c.server, c.learner_session, id, attempt)

    assert {:error, :closed} =
             Task.async(fn ->
               ProtectedAssessment.save(c.server, id, attempt, "wrong connection")
             end)
             |> Task.await()

    assert_receive {:protected_assessment_closed, ^id, ^attempt, :expired}, 5_000
    assert {:error, :closed} = ProtectedAssessment.save(c.server, id, attempt, "late")

    assert {:ok, %{assignment: restarted_id, attempt: interrupted}} =
             ProtectedAssessment.retest(
               c.server,
               c.teacher_session,
               id,
               attempt,
               "pv2-b",
               window()
             )

    assert {:ok, %{questions: _}} =
             ProtectedAssessment.start(c.server, c.learner_session, restarted_id, interrupted)

    assert :ok =
             ProtectedAssessment.save(c.server, restarted_id, interrupted, "Saved before restart")

    :ok = stop_supervised(ProtectedAssessment)
    server = start_supervised!({ProtectedAssessment, c.opts})

    assert {:error, :closed} =
             ProtectedAssessment.start(server, c.learner_session, restarted_id, interrupted)

    assert {:ok, %{status: :disconnected, answers: "Saved before restart"}} =
             ProtectedAssessment.review(server, c.teacher_session, restarted_id, interrupted)
  end

  defp identity(subject) do
    principal = Principal.new_id()
    identity = %{issuer: @origin, subject: subject}
    bindings = Application.get_env(:biz_kit_identity, :bindings, [])

    Application.put_env(:biz_kit_identity, :bindings, [
      Map.put(identity, :principal, principal) | bindings
    ])

    session = Sessions.create(principal, identity)

    on_exit(fn ->
      Sessions.revoke(session)
      Application.put_env(:biz_kit_identity, :bindings, bindings)
    end)

    {principal, Sessions.reference(session)}
  end

  defp assign(c, window) do
    assert {:ok, assignment} =
             ProtectedAssessment.assign(c.server, c.teacher_session, c.learner, "pv2-a", window)

    assignment
  end

  defp window do
    now = System.system_time(:second)
    %{opens_at: now - 1, latest_start: now + 30, ends_at: now + 120}
  end

  defp wait_until(time) do
    Process.sleep(max(time * 1000 - System.system_time(:millisecond), 0))
  end

  defp assert_status(c, id, status, attempts \\ 100)
  defp assert_status(_c, _id, _status, 0), do: flunk("assessment did not close")

  defp assert_status(c, id, status, attempts) do
    case ProtectedAssessment.status(c.server, c.learner_session, id) do
      {:ok, %{status: ^status}} ->
        :ok

      _ ->
        Process.sleep(25)
        assert_status(c, id, status, attempts - 1)
    end
  end

  defp serve(c, id, attempt) do
    plug = fn conn, _ ->
      AssessmentSocket.upgrade(conn, c.server, c.learner_session, id, attempt, @origin)
    end

    server =
      start_supervised!({Bandit, plug: plug, port: 0, ip: {127, 0, 0, 1}, startup_log: false})

    {:ok, {_address, port}} = ThousandIsland.listener_info(server)
    port
  end

  defp connect(port) do
    {:ok, socket} = :gen_tcp.connect({127, 0, 0, 1}, port, [:binary, active: false], 2_000)
    key = Base.encode64(:crypto.strong_rand_bytes(16))

    :ok =
      :gen_tcp.send(socket, [
        "GET /test HTTP/1.1\r\nHost: school.example.test\r\nOrigin: ",
        @origin,
        "\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Version: 13\r\nSec-WebSocket-Key: ",
        key,
        "\r\n\r\n"
      ])

    {headers, rest} = read_headers(socket, <<>>)
    assert String.starts_with?(headers, "HTTP/1.1 101")
    {socket, rest}
  end

  defp read_headers(socket, pending) do
    case :binary.split(pending, "\r\n\r\n") do
      [headers, body] ->
        {headers, body}

      [_] ->
        assert {:ok, bytes} = :gen_tcp.recv(socket, 0, 2_000)
        read_headers(socket, pending <> bytes)
    end
  end

  defp read_json(socket, pending) do
    {<<1::1, 0::3, 1::4, 0::1, size::7>>, pending} = take(socket, pending, 2)

    {size, pending} =
      case size do
        126 ->
          {<<size::16>>, tail} = take(socket, pending, 2)
          {size, tail}

        size ->
          {size, pending}
      end

    {bytes, pending} = take(socket, pending, size)
    {Jason.decode!(bytes), pending}
  end

  defp take(_socket, pending, size) when byte_size(pending) >= size do
    <<head::binary-size(size), tail::binary>> = pending
    {head, tail}
  end

  defp take(socket, pending, size) do
    assert {:ok, bytes} = :gen_tcp.recv(socket, size - byte_size(pending), 2_000)
    take(socket, pending <> bytes, size)
  end

  defp send_json(socket, term) do
    data = Jason.encode!(term)
    mask = :crypto.strong_rand_bytes(4)
    repeated = :binary.copy(mask, div(byte_size(data) + 3, 4))
    encoded = :crypto.exor(data, binary_part(repeated, 0, byte_size(data)))
    :gen_tcp.send(socket, [<<0x81, 1::1, byte_size(data)::7>>, mask, encoded])
  end
end
