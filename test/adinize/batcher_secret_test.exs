defmodule Adinize.BatcherSecretTest do
  # Every way the batcher's processes can reach a log, and none shows the key.
  use ExUnit.Case, async: true

  alias Adinize.Test.Stub

  defp secret, do: "adzsk_never_printed_#{System.unique_integer([:positive])}"

  defp start_batcher!(name, extra) do
    opts =
      Keyword.merge(Stub.opts(name), Keyword.merge([name: name, flush_interval: 60_000], extra))

    start_supervised!({Adinize.Batcher, opts}, id: name)
  end

  defp queue(name), do: Process.whereis(Adinize.Batcher.queue_name(name))

  # Elixir's inspect, inspect without the Inspect protocol, and Erlang's ~p.
  defp printed(term) do
    Enum.join(
      [
        inspect(term, limit: :infinity, printable_limit: :infinity),
        inspect(term, structs: false, limit: :infinity, printable_limit: :infinity),
        to_string(:io_lib.format("~p", [term]))
      ],
      "\n"
    )
  end

  test "neither :sys.get_status nor :sys.get_state of any batcher process shows the key" do
    name = :secret_sys
    key = secret()
    supervisor = start_batcher!(name, secret_key: key)

    task_supervisor = Process.whereis(Adinize.Batcher.task_supervisor_name(name))

    for process <- [queue(name), supervisor, task_supervisor],
        output <- [:sys.get_status(process), :sys.get_state(process)] do
      refute printed(output) =~ key
    end

    # Control: the output does show the state that held the key.
    assert printed(:sys.get_state(queue(name))) =~ "client_opts"
  end

  test "a batcher started with start_link, not from a child spec, hides it too" do
    name = :secret_start_link
    key = secret()

    {:ok, supervisor} =
      Adinize.Batcher.start_link(Keyword.merge(Stub.opts(name), name: name, secret_key: key))

    refute printed(:sys.get_state(supervisor)) =~ key
    refute printed(:sys.get_state(queue(name))) =~ key

    Supervisor.stop(supervisor)
  end

  test "a proxy password in req_options does not show either" do
    name = :secret_proxy
    password = secret()

    supervisor =
      start_batcher!(name,
        req_options: [
          connect_options: [proxy_headers: [{"proxy-authorization", password}]]
        ]
      )

    for process <- [queue(name), supervisor] do
      refute printed(:sys.get_state(process)) =~ password
    end
  end

  test "the child spec a host supervisor keeps and reports does not show the key" do
    key = secret()
    spec = Adinize.Batcher.child_spec(secret_key: key, shutdown: 1_234)

    refute printed(spec) =~ key
    assert spec.shutdown == 1_234
  end

  test "an option the batcher has no use for, or a password in base_url, does not show" do
    name = :secret_unknown_option
    value = secret()

    supervisor =
      start_batcher!(name,
        secretkey: value,
        connect_options: [proxy_headers: [{"proxy-authorization", value}]],
        base_url: "https://user:#{value}@adinize.invalid"
      )

    for process <- [queue(name), supervisor] do
      refute printed(:sys.get_state(process)) =~ value
    end

    # Control: the options that hold no secret stay readable.
    assert :sys.get_state(queue(name)).flush_interval == 60_000
    assert printed(:sys.get_state(supervisor)) =~ "secret_unknown_option"
  end

  test "options that are not a keyword list are refused without printing them" do
    key = secret()

    for options <- [
          %{secret_key: key},
          [[secret_key: key]],
          [{"secret_key", key}],
          {:secret_key, key}
        ],
        start <- [&Adinize.Batcher.child_spec/1, &Adinize.Batcher.start_link/1] do
      {error, stacktrace} =
        try do
          start.(options)
          flunk("the batcher took options that are not a keyword list")
        rescue
          error in ArgumentError -> {error, __STACKTRACE__}
        end

      refute Exception.format(:error, error, stacktrace) =~ key
      refute printed(stacktrace) =~ key
    end
  end

  test "the queue's crash report does not show the key" do
    name = :secret_crash
    key = secret()
    start_batcher!(name, secret_key: key)
    pid = queue(name)

    log =
      ExUnit.CaptureLog.capture_log(fn ->
        ref = Process.monitor(pid)
        # No clause takes this call, so the queue crashes, and both its
        # state and the failed call's arguments go into the report.
        catch_exit(GenServer.call(pid, :no_such_call))
        assert_receive {:DOWN, ^ref, :process, ^pid, _reason}
        # The report is logged before the process exits; the restarted
        # queue answering means the supervisor handled the exit too.
        _ = :sys.get_state(Module.concat(name, :Supervisor))
        Logger.flush()
      end)

    assert log =~ "client_opts"
    refute log =~ key
  end

  test "a call that dies with the queue does not print the event's options" do
    name = :secret_message
    key = secret()
    start_batcher!(name, [])
    pid = queue(name)

    # A suspended queue leaves the call unanswered, as a busy one does. The
    # exit reason of that call, which OTP prints, carries the whole message.
    :ok = :sys.suspend(pid)

    caller =
      Task.async(fn ->
        catch_exit(
          Adinize.Batcher.enqueue(name, "Lead",
            secret_key: key,
            user: [email: "jane@example.com"]
          )
        )
      end)

    wait_for_message(pid)
    Process.exit(pid, :kill)
    reason = Task.await(caller)

    assert printed(reason) =~ "enqueue"
    refute printed(reason) =~ key
    refute printed(reason) =~ "jane@example.com"
  end

  defp wait_for_message(pid) do
    case Process.info(pid, :message_queue_len) do
      {:message_queue_len, 0} -> wait_for_message(pid)
      _ -> :ok
    end
  end

  test "a flush still authenticates with the key, on a tick and on stop" do
    name = :secret_flush
    key = secret()
    Stub.respond(name, 200, Stub.accepted("a"))

    {:ok, supervisor} =
      Adinize.Batcher.start_link(
        Keyword.merge(Stub.opts(name), name: name, secret_key: key, flush_interval: 20)
      )

    assert :ok = Adinize.Batcher.enqueue(name, "Lead", event_id: "a")
    assert_receive {:request, conn, _raw}, 1_000
    assert Plug.Conn.get_req_header(conn, "authorization") == ["Bearer " <> key]

    # Held by a batcher whose tick never comes, so only the stop sends it.
    :ok = Supervisor.stop(supervisor)

    {:ok, supervisor} =
      Adinize.Batcher.start_link(
        Keyword.merge(Stub.opts(name), name: name, secret_key: key, flush_interval: 60_000)
      )

    assert :ok = Adinize.Batcher.enqueue(name, "Lead", event_id: "a")
    Supervisor.stop(supervisor)

    assert_received {:request, conn, _raw}
    assert Plug.Conn.get_req_header(conn, "authorization") == ["Bearer " <> key]
  end
end
