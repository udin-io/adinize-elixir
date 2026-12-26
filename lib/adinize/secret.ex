defmodule Adinize.Secret do
  @moduledoc false
  # A value that prints as a function, never as itself. `inspect/1`, `:sys`
  # and OTP's own reports show `#Function<...>` or `#Fun<...>`, so a process
  # can hold the API key in its state and arguments. A function holds it,
  # not a struct field with a custom `Inspect`: `inspect(x, structs: false)`
  # and Erlang's `~p` skip `Inspect`.

  defstruct [:reveal]

  # Hide every option but these, so a key under a misspelt name, a password
  # in `:base_url` or a proxy password in `:req_options` stays hidden too.
  @readable_opts [
    :name,
    :flush_interval,
    :max_batch,
    :max_queue,
    :shutdown,
    :receive_timeout,
    :default_country
  ]

  def hide(value), do: %__MODULE__{reveal: fn -> value end}

  def reveal(%__MODULE__{reveal: reveal}), do: reveal.()
  def reveal(value), do: value

  # Anything but a keyword list is refused here, with a message that does not
  # echo it: `Keyword.get/3` would raise with the options in its stacktrace.
  def hide_opts(opts) do
    if not Keyword.keyword?(opts),
      do: raise(ArgumentError, "Adinize.Batcher options must be a keyword list")

    Enum.map(opts, fn
      {key, value} when key in @readable_opts -> {key, value}
      {key, %__MODULE__{}} = hidden when is_atom(key) -> hidden
      {key, value} -> {key, hide(value)}
    end)
  end
end
