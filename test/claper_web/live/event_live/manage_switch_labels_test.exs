defmodule ClaperWeb.EventLive.ManageSwitchLabelsTest do
  use ClaperWeb.ConnCase

  import Phoenix.LiveViewTest
  import Claper.PresentationsFixtures

  setup [:register_and_log_in_user]

  setup %{user: user} do
    presentation_file = presentation_file_fixture(%{user: user, length: 2}, [:event])
    presentation_state_fixture(%{presentation_file: presentation_file, poll_visible: false})
    %{presentation_file: presentation_file, event: presentation_file.event}
  end

  # A switch that is on next to "Hide ..." reads as if hiding were on.
  test "a switch names what it turns on, whichever way it stands", %{
    conn: conn,
    presentation_file: presentation_file,
    event: event
  } do
    Claper.WordCloudsFixtures.word_cloud_fixture(%{
      presentation_file: presentation_file,
      enabled: true,
      show_results: true
    })

    {:ok, _} =
      Claper.Presentations.update_presentation_state(
        Claper.Repo.get_by!(Claper.Presentations.PresentationState,
          presentation_file_id: presentation_file.id
        ),
        %{
          poll_visible: true,
          chat_visible: true,
          chat_enabled: true,
          anonymous_chat_enabled: true,
          message_reaction_enabled: true
        }
      )

    {:ok, _manager, html} = live(conn, ~p"/e/#{event.code}/manage")

    assert html =~ "Show the word cloud to attendees"
    assert html =~ "Show results on presentation"
    assert html =~ "Show messages"
    assert html =~ "Enable messages"
    assert html =~ "Allow anonymous messages"
    assert html =~ "Enable reactions"
    refute html =~ "Hide the word cloud from attendees"
    refute html =~ "Hide results on presentation"
    refute html =~ "Hide messages"
    refute html =~ "Disable messages"
    refute html =~ "Reject anonymous messages"
    refute html =~ "Disable reactions"
  end
end
