defmodule Adinize.Retry do
  @moduledoc false
  # Retries a send that returns {:ok, _} | {:error, %Adinize.Error{}}, up to
  # 5 total attempts. 429 and 503 wait the server's Retry-After (falling
  # back to the same backoff as other 5xx when the server gives none, and
  # returning the answer at once when it asks for more than 60 s, as
  # adinize-js does, so a hostile or broken server cannot park the caller);
  # any other 5xx, a
  # timeout or a transport error backs off with full jitter; a 400, 401 or
  # any other non-retryable error returns on the first attempt. Shared by
  # `Adinize.track/2` (retry: true) and `Adinize.Batcher.Queue`, so both
  # retry the exact same way.

  alias Adinize.Error

  @max_attempts 5
  @base_ms 200
  @cap_ms 10_000
  @max_retry_after_s 60
  # The two answers whose Retry-After the server means the caller to wait.
  @waits_retry_after [429, 503]

  @spec run((-> {:ok, term()} | {:error, Error.t()}), keyword()) ::
          {:ok, term()} | {:error, Error.t()}
  def run(fun, opts \\ []) when is_function(fun, 0) do
    attempt(fun, 1, opts)
  end

  defp attempt(fun, attempt_no, opts) do
    case fun.() do
      {:ok, _} = ok ->
        ok

      {:error, %Error{} = error} = failure ->
        with true <- attempt_no < @max_attempts and retryable?(error),
             {:ok, ms} <- delay_ms(error, attempt_no, opts) do
          after_sleep(sleep(ms, opts), fun, attempt_no, opts)
        else
          _ -> failure
        end
    end
  end

  # A :sleep that returns :last could not wait that long: send once more now,
  # and no more.
  defp after_sleep(:last, fun, _attempt_no, _opts), do: fun.()
  defp after_sleep(_slept, fun, attempt_no, opts), do: attempt(fun, attempt_no + 1, opts)

  @doc false
  @spec retryable?(Error.t()) :: boolean()
  def retryable?(%Error{status: 429}), do: true
  def retryable?(%Error{status: status}) when is_integer(status) and status >= 500, do: true
  def retryable?(%Error{status: nil, reason: :timeout}), do: true
  def retryable?(%Error{status: nil, code: "TIMEOUT"}), do: true
  def retryable?(%Error{status: nil, code: "TRANSPORT_ERROR"}), do: true
  def retryable?(%Error{}), do: false

  defp delay_ms(%Error{status: status, retry_after: seconds}, _attempt_no, _opts)
       when status in @waits_retry_after and is_integer(seconds) and
              seconds > @max_retry_after_s,
       do: :give_up

  defp delay_ms(%Error{status: status, retry_after: seconds}, _attempt_no, _opts)
       when status in @waits_retry_after and is_integer(seconds) and seconds >= 0,
       do: {:ok, seconds * 1_000}

  defp delay_ms(%Error{}, attempt_no, opts), do: {:ok, backoff_ms(attempt_no, opts)}

  defp backoff_ms(attempt_no, opts) do
    base = Keyword.get(opts, :base_ms, @base_ms)
    cap = Keyword.get(opts, :cap_ms, @cap_ms)
    ceiling = min(cap, base * Integer.pow(2, attempt_no - 1))
    Enum.random(1..max(ceiling, 1))
  end

  defp sleep(ms, opts), do: Keyword.get(opts, :sleep, &Process.sleep/1).(ms)
end
