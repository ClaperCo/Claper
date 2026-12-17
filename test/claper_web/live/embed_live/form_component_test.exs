defmodule ClaperWeb.EmbedLive.FormComponentTest do
  use ClaperWeb.ConnCase

  import Phoenix.LiveViewTest
  import Claper.{EmbedsFixtures, PresentationsFixtures}

  alias Claper.Embeds

  # Minimal test-only host: `live_isolated/3` needs a LiveView, so this renders the
  # form component the same way the manage page does.
  defmodule HostLive do
    use Phoenix.LiveView

    @impl true
    def mount(_params, session, socket) do
      presentation_file =
        Claper.Presentations.get_presentation_file!(session["presentation_file_id"])

      embed = Claper.Embeds.get_embed!(session["embed_id"])

      {:ok,
       Phoenix.Component.assign(socket,
         event_uuid: session["event_uuid"],
         presentation_file: presentation_file,
         embed: embed
       )}
    end

    @impl true
    def render(assigns) do
      ~H"""
      <.live_component
        module={ClaperWeb.EmbedLive.FormComponent}
        id="embed-create"
        event_uuid={@event_uuid}
        current_user={nil}
        presentation_file={@presentation_file}
        embed={@embed}
        live_action={:edit}
        position={0}
        return_to="/"
      />
      """
    end
  end

  test "save cannot move an embed to another event's presentation file", %{conn: conn} do
    presentation_file = presentation_file_fixture(%{}, [:event])
    other_presentation_file = presentation_file_fixture()
    embed = embed_fixture(%{presentation_file_id: presentation_file.id})

    {:ok, view, _html} =
      live_isolated(conn, HostLive,
        session: %{
          "event_uuid" => presentation_file.event.uuid,
          "presentation_file_id" => presentation_file.id,
          "embed_id" => embed.id
        }
      )

    view
    |> form("#embed-form")
    |> render_submit(%{
      embed: %{
        title: "updated title",
        provider: "youtube",
        content: "https://www.youtube.com/watch?v=9bZkp7q19f0",
        presentation_file_id: other_presentation_file.id
      }
    })

    updated = Embeds.get_embed!(embed.id)
    assert updated.title == "updated title"
    assert updated.presentation_file_id == presentation_file.id
  end
end
