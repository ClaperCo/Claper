defmodule Claper.Quizzes.Drafts do
  @moduledoc """
  Keeps the answers an attendee has picked in a quiz they have not sent yet,
  so a phone that drops its connection mid quiz picks up where it was.

  Drafts live in memory on the node that served the attendee and are dropped
  after a day without a change.
  """

  use GenServer

  @table __MODULE__
  @max_age :timer.hours(24)
  @sweep_every :timer.hours(1)

  def start_link(_opts), do: GenServer.start_link(__MODULE__, nil, name: __MODULE__)

  @doc "Remembers the question on screen and the picked option ids."
  def put(participant, quiz_id, question_idx, option_ids) do
    :ets.insert(@table, {{participant, quiz_id}, question_idx, option_ids, now()})
    :ok
  end

  @doc "Returns `{question_idx, option_ids}` or nil."
  def get(participant, quiz_id) do
    case :ets.lookup(@table, {participant, quiz_id}) do
      [{_key, idx, option_ids, _at}] -> {idx, option_ids}
      [] -> nil
    end
  end

  def delete(participant, quiz_id) do
    :ets.delete(@table, {participant, quiz_id})
    :ok
  end

  @impl true
  def init(nil) do
    :ets.new(@table, [:named_table, :public, :set, write_concurrency: true])
    schedule_sweep()
    {:ok, nil}
  end

  @impl true
  def handle_info(:sweep, state) do
    oldest = now() - @max_age
    :ets.select_delete(@table, [{{:_, :_, :_, :"$1"}, [{:<, :"$1", oldest}], [true]}])
    schedule_sweep()
    {:noreply, state}
  end

  defp schedule_sweep, do: Process.send_after(self(), :sweep, @sweep_every)

  defp now, do: System.monotonic_time(:millisecond)
end
