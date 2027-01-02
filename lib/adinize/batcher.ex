defmodule Adinize.Batcher do
  @moduledoc """
  Sends events queued by `Adinize.track_async/2` in the background.

      children = [{Adinize.Batcher, flush_interval: 1_000, max_batch: 100}]

  A thin supervisor over the process that holds the queue
  (an internal queue module) and the `Task.Supervisor` that runs each HTTP
  send, so a crash mid-send never loses the rest of the queue.

  Options: `:name` (default `Adinize.Batcher`), `:flush_interval` (ms,
  default 1,000), `:max_batch` (1 to 100, default 100), `:max_queue`
  (default 10,000 — past this, `track_async/2` returns
  `{:error, :queue_full}` and `[:adinize, :event, :dropped]` fires; events
  waiting to be sent again count toward it),
  `:shutdown` (ms, default 5,000 — how long a stop gets to flush what is
  held), plus `:secret_key`, `:base_url`, `:receive_timeout`,
  `:req_options`, `:default_country`.
  """

  use Supervisor

  alias Adinize.Batcher.Queue
  alias Adinize.Secret

  def start_link(opts \\ []) do
    opts = Secret.hide_opts(opts)
    name = Keyword.get(opts, :name, __MODULE__)
    Supervisor.start_link(__MODULE__, opts, name: supervisor_name(name))
  end

  def child_spec(opts) do
    # The host's supervisor keeps these as start arguments and prints them
    # in its reports, so the key is hidden from here on.
    opts = Secret.hide_opts(opts)
    default = super(opts)
    Map.put(default, :shutdown, Keyword.get(opts, :shutdown, Queue.default_shutdown()))
  end

  @impl true
  def init(opts) do
    name = Keyword.get(opts, :name, __MODULE__)

    children = [
      {Task.Supervisor, name: task_supervisor_name(name)},
      # The queue ends its own stop within :shutdown. A worker's default 5 s
      # would kill it first under a longer :shutdown, and lose its events with
      # no report.
      Supervisor.child_spec({Queue, Keyword.put(opts, :name, name)}, shutdown: :infinity)
    ]

    Supervisor.init(children, strategy: :one_for_one)
  end

  @doc false
  def queue_name(name), do: Module.concat(name, :Queue)
  @doc false
  def task_supervisor_name(name), do: Module.concat(name, :TaskSupervisor)
  defp supervisor_name(name), do: Module.concat(name, :Supervisor)

  @doc """
  Enqueues one event for the batcher named `name` (default
  `Adinize.Batcher`) to send later. Returns `{:error, :batcher_not_started}`
  when no batcher by that name is running, `{:error, :queue_full}` at
  `:max_queue`, or the same `{:error, %Adinize.Error{}}` `track/2` would
  return for the same options — the event was never queued.
  """
  @spec enqueue(atom(), String.t(), keyword()) ::
          :ok | {:error, :batcher_not_started | :queue_full | Adinize.Error.t()}
  def enqueue(name \\ __MODULE__, event_name, opts) do
    case Process.whereis(queue_name(name)) do
      nil ->
        {:error, :batcher_not_started}

      pid ->
        # A call that times out or dies prints its message, and `opts` holds
        # raw personal fields, or the key passed here by mistake.
        GenServer.call(pid, {:enqueue, event_name, Secret.hide(opts)})
    end
  end
end
