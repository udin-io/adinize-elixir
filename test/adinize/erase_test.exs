defmodule Adinize.EraseTest do
  use ExUnit.Case, async: true

  alias Adinize.Test.Stub

  @email_hash Adinize.Hash.email("jane@example.com")
  @hex String.duplicate("a", 64)

  defp respond(status, body, headers \\ []), do: Stub.respond(__MODULE__, status, body, headers)

  defp erase(people, opts \\ []),
    do: Adinize.erase(people, Keyword.merge(Stub.opts(__MODULE__), opts))

  defp sent do
    assert_received {:request, conn, raw}
    {conn, Jason.decode!(raw)}
  end

  describe "the request" do
    test "posts the people's hashes to /api/server/v1/erasures, with the key only in the bearer header" do
      respond(202, %{"accepted" => 1})

      assert {:ok, 1} = erase([[email: " Jane@Example.com "]])

      {conn, body} = sent()
      assert conn.method == "POST"
      assert conn.request_path == "/api/server/v1/erasures"
      assert Plug.Conn.get_req_header(conn, "authorization") == ["Bearer " <> Stub.key()]
      assert body == %{"people" => [%{"email_hash" => @email_hash}]}
      refute Jason.encode!(body) =~ Stub.key()
    end

    test "a phone sends both hashes of one E.164 number, and never its digits" do
      respond(202, %{"accepted" => 1})

      erase([[phone: "0100 123 4567"]], default_country: "EG")

      {_conn, %{"people" => [person]}} = sent()

      assert person == %{
               "phone_hash" => Adinize.Hash.phone("+201001234567"),
               "phone_digits_hash" => Adinize.Hash.phone_digits("+201001234567")
             }

      refute Jason.encode!(person) =~ "1001234567"
    end

    test "pre-hashed keys go as given, from a keyword list or a map" do
      respond(202, %{"accepted" => 2})

      assert {:ok, 2} =
               erase([
                 [email_hash: @hex, phone_digits_hash: @hex],
                 %{phone_hash: @hex}
               ])

      {_conn, body} = sent()

      assert body["people"] == [
               %{"email_hash" => @hex, "phone_digits_hash" => @hex},
               %{"phone_hash" => @hex}
             ]
    end

    test "a nil field is left out, as a nil user field is" do
      respond(202, %{"accepted" => 1})

      erase([[email: "jane@example.com", phone: nil]])

      {_conn, body} = sent()
      assert body["people"] == [%{"email_hash" => @email_hash}]
    end

    test "100 people go out in one request" do
      respond(202, %{"accepted" => 100})

      assert {:ok, 100} = erase(List.duplicate([email_hash: @hex], 100))

      {_conn, body} = sent()
      assert length(body["people"]) == 100
    end

    test "config :adinize, :default_country applies as it does for track/2" do
      respond(202, %{"accepted" => 1})
      Application.put_env(:adinize, :default_country, "EG")
      on_exit(fn -> Application.delete_env(:adinize, :default_country) end)

      erase([[phone: "0100 123 4567"]])

      {_conn, %{"people" => [person]}} = sent()
      assert person["phone_hash"] == Adinize.Hash.phone("+201001234567")
    end
  end

  describe "people the SDK refuses to send" do
    test "101 people are TOO_MANY_PEOPLE and nothing is sent" do
      respond(202, %{"accepted" => 101})

      assert {:error, %Adinize.Error{code: "TOO_MANY_PEOPLE"}} =
               erase(List.duplicate([email_hash: @hex], 101))

      refute_received {:request, _, _}
    end

    for {label, people, opts} <- [
          {"no people", [], []},
          {"people that is not a list", %{email: "a@b.co"}, []},
          {"an improper list", [[email_hash: String.duplicate("a", 64)] | :tail], []},
          {"a person that is not a keyword list or map", ["a@b.co"], []},
          {"a struct as a person", [~D[2026-01-01]], []},
          {"a person with no field", [[]], []},
          {"a person whose only field hashes to nothing", [[email: "   "]], []},
          {"a person whose phone has no E.164 form", [[phone: "0100 123 4567"]], []},
          {"an unknown field", [[phone_number: "+201001234567"]], []},
          {"a field only events take", [[first_name: "Jane"]], []},
          {"a bad pre-hashed key", [[email_hash: "ABC"]], []},
          {"a non-string email", [[email: 123]], []},
          {"a phone with phone_hash",
           [[phone: "+201001234567", phone_hash: String.duplicate("a", 64)]], []},
          {"an unknown option", [[email: "a@b.co"]], [evnt_id: "x"]},
          {"options that are not a keyword list", [[email: "a@b.co"]], [:retry]},
          {"an unknown default_country", [[email: "a@b.co"]], [default_country: "XX"]},
          {"a retry that is not true or false", [[email: "a@b.co"]], [retry: "yes"]},
          {"a phone with no E.164 form beside an email, which would erase only the email",
           [[email: "a@b.co", phone: "12345"]], []},
          {"a blank email beside a phone", [[email: " ", phone: "+201001234567"]], []},
          {"a field named twice", [[email: "a@b.co", email: "c@d.co"]], []},
          {"email beside email_hash", [[email: "a@b.co", email_hash: String.duplicate("a", 64)]],
           []}
        ] do
      test "INVALID_OPTION, nothing sent: #{label}" do
        respond(202, %{"accepted" => 1})

        assert {:error, %Adinize.Error{code: "INVALID_OPTION"}} =
                 Adinize.erase(
                   unquote(Macro.escape(people)),
                   unquote(opts) ++ Stub.opts(__MODULE__)
                 )

        refute_received {:request, _, _}
      end
    end

    test "a refusal names the person and the field, never the value" do
      respond(202, %{"accepted" => 1})

      assert {:error, %Adinize.Error{code: "INVALID_OPTION", message: message}} =
               erase([[email_hash: @hex], [email_hash: "jane@example.com"]])

      assert message =~ "people[1]"
      assert message =~ "email_hash"
      refute message =~ "jane@example.com"
    end

    test "a phone that cannot be hashed names the person and the field, never the value" do
      respond(202, %{"accepted" => 1})

      assert {:error, %Adinize.Error{code: "INVALID_OPTION", message: message}} =
               erase([[email: "jane@example.com", phone: "0100 999"]])

      assert message =~ "people[0]"
      assert message =~ "phone"
      refute message =~ "0100 999"
      refute message =~ "jane"
    end

    test "a person with nothing left names the person, never the value" do
      respond(202, %{"accepted" => 1})

      assert {:error, %Adinize.Error{message: message}} = erase([[phone: "0100 999"]])

      assert message =~ "people[0]"
      refute message =~ "0100 999"
    end

    test "no secret_key is MISSING_SECRET_KEY and nothing is sent" do
      respond(202, %{"accepted" => 1})

      assert {:error, %Adinize.Error{code: "MISSING_SECRET_KEY"}} =
               Adinize.erase([[email_hash: @hex]], req_options: [plug: {Req.Test, __MODULE__}])

      refute_received {:request, _, _}
    end
  end

  describe "the answer" do
    test "401 returns the server's INVALID_KEY" do
      respond(401, %{"error" => %{"code" => "INVALID_KEY", "message" => "unknown key"}})

      assert {:error, %Adinize.Error{status: 401, code: "INVALID_KEY", message: "unknown key"}} =
               erase([[email_hash: @hex]])
    end

    test "422 carries the server's field errors, which echo no value" do
      errors = [
        %{"field" => "people[0].email_hash", "code" => "INVALID_HASH", "message" => "not a hash"}
      ]

      respond(422, %{"errors" => errors})

      assert {:error, %Adinize.Error{status: 422, code: "INVALID_REQUEST"} = error} =
               erase([[email_hash: @hex]])

      # Read at run time, so this file still compiles against a struct
      # without the field.
      assert Map.get(error, :errors) == [
               %{field: "people[0].email_hash", code: "INVALID_HASH", message: "not a hash"}
             ]
    end

    test "429 carries Retry-After in seconds" do
      respond(
        429,
        %{"error" => %{"code" => "RATE_LIMITED", "message" => "slow down"}},
        [{"retry-after", "12"}]
      )

      assert {:error, %Adinize.Error{status: 429, code: "RATE_LIMITED", retry_after: 12}} =
               erase([[email_hash: @hex]])
    end

    test "200 is not the documented success" do
      respond(200, %{"accepted" => 1})

      assert {:error, %Adinize.Error{status: 200, code: "HTTP_ERROR"}} =
               erase([[email_hash: @hex]])
    end

    for body <- [%{}, %{"accepted" => -1}, %{"accepted" => "1"}, {:json_text, "{not json"}] do
      test "a 202 without a count is INVALID_RESPONSE: #{inspect(body)}" do
        respond(202, unquote(Macro.escape(body)))

        assert {:error, %Adinize.Error{status: 202, code: "INVALID_RESPONSE"}} =
                 erase([[email_hash: @hex]])
      end
    end

    test "retry: true sends the same people again after a 429, then returns the count" do
      test = self()
      {:ok, calls} = Agent.start_link(fn -> 0 end)

      Req.Test.stub(__MODULE__, fn conn ->
        {:ok, raw, conn} = Plug.Conn.read_body(conn)
        send(test, {:request, conn, raw})

        case Agent.get_and_update(calls, &{&1, &1 + 1}) do
          0 ->
            conn
            |> Plug.Conn.put_resp_header("retry-after", "0")
            |> Plug.Conn.put_status(429)
            |> Req.Test.json(%{"error" => %{"code" => "RATE_LIMITED", "message" => "wait"}})

          _ ->
            conn |> Plug.Conn.put_status(202) |> Req.Test.json(%{"accepted" => 1})
        end
      end)

      assert {:ok, 1} = erase([[email_hash: @hex]], retry: true)
      assert_received {:request, _, first}
      assert_received {:request, _, second}
      assert first == second
    end

    test "without retry: true a 429 returns at once" do
      respond(429, %{"error" => %{"code" => "RATE_LIMITED", "message" => "wait"}}, [
        {"retry-after", "0"}
      ])

      assert {:error, %Adinize.Error{status: 429}} = erase([[email_hash: @hex]])
      assert_received {:request, _, _}
      refute_received {:request, _, _}
    end

    test "the error never holds the secret key" do
      respond(500, {:text, "oops " <> Stub.key()})

      assert {:error, error} = erase([[email_hash: @hex]])
      refute inspect(error) =~ Stub.key()
    end
  end

  test "telemetry spans the erasure with the person count, never the key or a value" do
    respond(202, %{"accepted" => 1})
    handler_id = "erase-telemetry-#{System.unique_integer([:positive])}"
    test = self()

    :telemetry.attach_many(
      handler_id,
      [[:adinize, :erasure, :start], [:adinize, :erasure, :stop]],
      fn event, measurements, metadata, _ ->
        send(test, {:telemetry, event, measurements, metadata})
      end,
      nil
    )

    on_exit(fn -> :telemetry.detach(handler_id) end)

    erase([[email: "jane@example.com", phone: "+201001234567"]])

    assert_received {:telemetry, [:adinize, :erasure, :start], _, %{person_count: 1}}

    assert_received {:telemetry, [:adinize, :erasure, :stop], _,
                     %{person_count: 1, status: :ok} = stop}

    for {_, value} <- stop, do: refute(inspect(value) =~ "jane")
    refute inspect(stop) =~ Stub.key()
  end
end
