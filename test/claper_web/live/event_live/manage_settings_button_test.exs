defmodule ClaperWeb.EventLive.ManageSettingsButtonTest do
  use ClaperWeb.ConnCase

  import Phoenix.LiveViewTest
  import Claper.{PollsFixtures, PresentationsFixtures}

  setup [:register_and_log_in_user]

  setup %{user: user} do
    presentation_file = presentation_file_fixture(%{user: user, length: 2}, [:event])
    presentation_state_fixture(%{presentation_file: presentation_file, poll_visible: false})
    %{presentation_file: presentation_file, event: presentation_file.event}
  end

  # The settings column only appears in the wide layout, so the button has to
  # stay until then.
  test "the settings button stays until the settings column appears", %{
    conn: conn,
    presentation_file: presentation_file,
    event: event
  } do
    poll_fixture(%{presentation_file_id: presentation_file.id, title: "Live poll", enabled: true})

    {:ok, manager, _html} = live(conn, ~p"/e/#{event.code}/manage")

    button = ~s(button[phx-click="toggle-settings-modal"].xl\\:hidden)
    assert has_element?(manager, button)

    manager |> element(button) |> render_click()
    assert has_element?(manager, "#settings-modal.modal-open")

    manager
    |> element(~s(#settings-modal-content button[phx-value-key="poll_visible"]))
    |> render_click()

    assert Claper.Repo.get_by!(Claper.Presentations.PresentationState,
             presentation_file_id: presentation_file.id
           ).poll_visible
  end

  # Between lg and xl the header holds the presenter button, the join link and
  # the settings button, and the centred logo would sit on top of them.
  test "the centre logo steps aside between lg and xl", %{conn: conn, event: event} do
    {:ok, manager, _html} = live(conn, ~p"/e/#{event.code}/manage")

    assert has_element?(manager, ~s(header div.lg\\:hidden.xl\\:flex > img[alt="Claper"]))
  end
end
