defmodule Adinize.RetryAfter503Test do
  use ExUnit.Case, async: true

  alias Adinize.{Client, Error, Retry}
  alias Adinize.Test.Stub

  # Answers 503 with `retry_after` to the first request and accepts the rest.
  # Each request's event ids come back to the test.
  defp busy_once(name, retry_after) do
    test = self()
    attempt = :counters.new(1, [])

    Req.Test.stub(name, fn conn ->
      {:ok, raw, conn} = Plug.Conn.read_body(conn)
      ids = Enum.map(Jason.decode!(raw)["events"], & &1["event_id"])
      :counters.add(attempt, 1, 1)
      send(test, {:at, System.monotonic_time(:millisecond)})
      send(test, {:sent, ids})

      if :counters.get(attempt, 1) == 1 do
        busy(conn, retry_after)
      else
        results = Enum.map(ids, &%{"event_id" => &1, "status" => "accepted"})
        Req.Test.json(conn, %{"results" => results})
      end
    end)
  end

  defp busy(conn, retry_after) do
    conn =
      if retry_after,
        do: Plug.Conn.put_resp_header(conn, "retry-after", retry_after),
        else: conn

    conn
    |> Plug.Conn.put_status(503)
    |> Req.Test.json(%{"error" => %{"code" => "UNAVAILABLE", "message" => "not now"}})
  end

  # The real client and retry policy, with the sleep recorded instead of slept.
  defp send_event(name, retry_after) do
    busy_once(name, retry_after)
    test = self()
    events = [%{"event_id" => "e1"}]

    Retry.run(fn -> Client.post_events(events, Stub.opts(name)) end,
      sleep: &send(test, {:slept, &1})
    )
  end

  test "a 503 waits the server's 10 seconds, then sends the same event again" do
    assert {:ok, [%{"status" => "accepted"}]} = send_event(:waits_10, "10")
    assert_received {:slept, 10_000}
    assert_received {:sent, ["e1"]}
    assert_received {:sent, ["e1"]}
    refute_received {:sent, _}
  end

  test "a 503 that asks for more than 60 seconds comes back at once" do
    assert {:error, %Error{status: 503, code: "UNAVAILABLE", retry_after: 61}} =
             send_event(:over_limit, "61")

    refute_received {:slept, _}
    assert_received {:sent, _}
    refute_received {:sent, _}
  end

  for {label, header} <- [
        {"no header", nil},
        {"a negative number", "-5"},
        {"a date", "Wed, 21 Oct 2026 07:28:00 GMT"},
        {"rubbish", "soon"}
      ] do
    test "a 503 with #{label} backs off as before" do
      name = :"unusable_#{unquote(label)}"
      assert {:ok, _} = send_event(name, unquote(header))
      assert_received {:slept, ms}
      assert ms in 1..200
    end
  end

  test "a 503 with zero resends at once" do
    assert {:ok, _} = send_event(:zero, "0")
    assert_received {:slept, 0}
  end

  defp start_batcher!(name, extra) do
    opts = Keyword.merge([name: name, flush_interval: 10] ++ Stub.opts(name), extra)
    start_supervised!({Adinize.Batcher, opts}, id: name)
    ref = :telemetry_test.attach_event_handlers(self(), [[:adinize, :event, :dropped]])
    on_exit(fn -> :telemetry.detach(ref) end)
    ref
  end

  defp stop_ms(name) do
    {us, :ok} = :timer.tc(fn -> stop_supervised!(name) end)
    div(us, 1_000)
  end

  test "the batcher holds its events for the wait, and a stop gives them one last attempt" do
    ref = start_batcher!(:stop_long_wait, [])
    busy_once(:stop_long_wait, "10")

    :ok = Adinize.Batcher.enqueue(:stop_long_wait, "Lead", event_id: "long")
    assert_receive {:sent, ["long"]}, 2_000
    # The old backoff had resent within 200 ms.
    refute_receive {:sent, _}, 500

    assert stop_ms(:stop_long_wait) < 2_000
    assert_received {:sent, ["long"]}
    refute_received {[:adinize, :event, :dropped], ^ref, _, %{event_id: "long"}}
  end

  test "a server still busy at that last attempt gets no more, and the events are reported" do
    ref = start_batcher!(:stop_still_busy, [])
    test = self()

    Req.Test.stub(:stop_still_busy, fn conn ->
      send(test, :hit)
      busy(conn, "10")
    end)

    :ok = Adinize.Batcher.enqueue(:stop_still_busy, "Lead", event_id: "busy")
    assert_receive :hit, 2_000

    stop_supervised!(:stop_still_busy)
    assert_received :hit
    refute_received :hit

    assert_received {[:adinize, :event, :dropped], ^ref, _,
                     %{event_id: "busy", reason: :retries_exhausted}}
  end

  test "a stop still waits when the wait fits in :shutdown" do
    ref = start_batcher!(:stop_short_wait, [])
    busy_once(:stop_short_wait, "1")

    :ok = Adinize.Batcher.enqueue(:stop_short_wait, "Lead", event_id: "short")
    assert_receive {:sent, ["short"]}, 2_000

    stop_supervised!(:stop_short_wait)
    assert_received {:sent, ["short"]}
    assert_received {:at, first}
    assert_received {:at, second}
    assert second - first >= 1_000
    refute_received {[:adinize, :event, :dropped], ^ref, _, %{event_id: "short"}}
  end

  test "a stop does not wait when the wait leaves no time for the answer" do
    ref = start_batcher!(:stop_no_margin, shutdown: 1_800)
    busy_once(:stop_no_margin, "1")

    :ok = Adinize.Batcher.enqueue(:stop_no_margin, "Lead", event_id: "tight")
    assert_receive {:sent, ["tight"]}, 2_000

    assert stop_ms(:stop_no_margin) < 900
    assert_received {:sent, ["tight"]}
    refute_received {[:adinize, :event, :dropped], ^ref, _, %{event_id: "tight"}}
  end

  # Every request answers 503. `waits` are the seconds each answer asks for.
  defp always_busy(name, waits, delay_ms) do
    test = self()
    attempt = :counters.new(1, [])

    Req.Test.stub(name, fn conn ->
      :counters.add(attempt, 1, 1)
      send(test, :hit)
      Process.sleep(delay_ms)
      busy(conn, Enum.at(waits, :counters.get(attempt, 1) - 1, List.last(waits)))
    end)
  end

  defp assert_hits_then_no_more(count) do
    for _ <- 1..count, do: assert_received(:hit)
    refute_received :hit
  end

  test "a 503 that arrives after the stop began gets one last attempt" do
    start_batcher!(:stop_mid_request, [])
    always_busy(:stop_mid_request, ["10"], 200)

    :ok = Adinize.Batcher.enqueue(:stop_mid_request, "Lead", event_id: "mid")
    assert_receive :hit, 2_000

    stop_supervised!(:stop_mid_request)
    assert_hits_then_no_more(1)
  end

  test "after a wait that fits the stop, a longer one still gets one last attempt" do
    ref = start_batcher!(:stop_two_waits, [])
    always_busy(:stop_two_waits, ["1", "10"], 0)

    :ok = Adinize.Batcher.enqueue(:stop_two_waits, "Lead", event_id: "two")
    assert_receive :hit, 2_000

    stop_supervised!(:stop_two_waits)
    assert_hits_then_no_more(2)

    assert_received {[:adinize, :event, :dropped], ^ref, _,
                     %{event_id: "two", reason: :retries_exhausted}}
  end

  test "events held for a resend count toward :max_queue, until they are sent" do
    name = :held_count
    # No tick between the two enqueues, so they go out as one request.
    start_batcher!(name, max_queue: 2, max_batch: 2, flush_interval: 60_000)
    busy_once(name, "1")

    :ok = Adinize.Batcher.enqueue(name, "Lead", event_id: "a")
    :ok = Adinize.Batcher.enqueue(name, "Lead", event_id: "b")
    assert_receive {:sent, ["a", "b"]}, 2_000
    assert {:error, :queue_full} = enqueue_until(name, &(&1 != :ok))

    assert_receive {:sent, ["a", "b"]}, 2_000
    assert :ok = enqueue_until(name, &(&1 == :ok))
  end

  # The batcher reads the server's answer a moment after the request arrives.
  defp enqueue_until(name, done?, tries \\ 100) do
    result = Adinize.Batcher.enqueue(name, "Lead", event_id: "extra")

    if done?.(result) or tries == 0 do
      result
    else
      Process.sleep(10)
      enqueue_until(name, done?, tries - 1)
    end
  end
end
