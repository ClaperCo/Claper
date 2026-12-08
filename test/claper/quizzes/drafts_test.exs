defmodule Claper.Quizzes.DraftsTest do
  use ExUnit.Case, async: false

  alias Claper.Quizzes.Drafts

  test "a draft comes back until it is deleted" do
    :ok = Drafts.put({:attendee, "a"}, 1, 2, [7, 8])

    assert Drafts.get({:attendee, "a"}, 1) == {2, [7, 8]}
    assert Drafts.get({:attendee, "b"}, 1) == nil

    :ok = Drafts.delete({:attendee, "a"}, 1)
    assert Drafts.get({:attendee, "a"}, 1) == nil
  end

  test "a draft left untouched for over a day is swept away" do
    day = :timer.hours(24)
    old = System.monotonic_time(:millisecond) - day - 1
    :ets.insert(Drafts, {{{:attendee, "old"}, 1}, 0, [1], old})
    :ok = Drafts.put({:attendee, "new"}, 1, 0, [1])

    send(Drafts, :sweep)
    :sys.get_state(Drafts)

    assert Drafts.get({:attendee, "old"}, 1) == nil
    assert Drafts.get({:attendee, "new"}, 1) == {0, [1]}
  end
end
