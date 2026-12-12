defmodule Adinize.Result do
  @moduledoc """
  The server's answer for one event.

  - `:accepted`: stored and queued for the platforms. An `event_id` the
    pixel holds from the browser pixel also answers `:accepted`: this
    event's data takes its place, unless adinize already sent it on.
  - `:duplicate`: the pixel already holds this `event_id` from a server
    event; nothing new was stored, so a retry is always safe.
  - `:rejected`: not stored; `errors` lists each field, code and message.

  `warnings` lists, for a stored event, each field a platform needs and the
  event lacks, such as `MISSING_FOR_PLATFORM` on `page_url` for `"meta"`.
  That platform is likely to refuse the event. Each error and warning names
  its `platform` (`"meta"`, `"tiktok"` or `"google_ads"`) when the server
  gives one, and `nil` otherwise.
  """

  defstruct [:event_id, :status, errors: [], warnings: []]

  @type status :: :accepted | :duplicate | :rejected
  @type issue :: %{
          field: String.t() | nil,
          code: String.t() | nil,
          message: String.t() | nil,
          platform: String.t() | nil
        }
  @type t :: %__MODULE__{
          event_id: String.t() | nil,
          status: status(),
          errors: [issue()],
          warnings: [issue()]
        }

  @statuses %{"accepted" => :accepted, "duplicate" => :duplicate, "rejected" => :rejected}

  @doc false
  def from_json(%{"status" => status} = result) when is_map_key(@statuses, status) do
    {:ok,
     %__MODULE__{
       event_id: string(result["event_id"]),
       status: Map.fetch!(@statuses, status),
       errors: result["errors"] |> List.wrap() |> Enum.map(&issue/1),
       warnings: result["warnings"] |> List.wrap() |> Enum.map(&issue/1)
     }}
  end

  def from_json(_result), do: :error

  defp issue(%{} = e) do
    %{
      field: string(e["field"]),
      code: string(e["code"]),
      message: string(e["message"]),
      platform: string(e["platform"])
    }
  end

  defp issue(_e), do: %{field: nil, code: nil, message: nil, platform: nil}

  defp string(value) when is_binary(value), do: value
  defp string(_value), do: nil
end
