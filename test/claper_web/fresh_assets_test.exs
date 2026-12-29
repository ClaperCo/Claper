defmodule ClaperWeb.FreshAssetsTest do
  use ClaperWeb.ConnCase, async: false

  import Phoenix.LiveViewTest
  import Claper.PresentationsFixtures

  setup %{conn: conn} do
    previous = ClaperWeb.Endpoint.config(:cache_static_manifest_latest)

    :ets.insert(
      ClaperWeb.Endpoint,
      {:cache_static_manifest_latest, %{"assets/app.css" => "assets/app-new.css"}}
    )

    on_exit(fn -> :ets.insert(ClaperWeb.Endpoint, {:cache_static_manifest_latest, previous}) end)

    presentation_file = presentation_file_fixture(%{}, [:event])
    presentation_state_fixture(%{presentation_file: presentation_file})

    %{conn: conn, path: ~p"/e/#{presentation_file.event.code}"}
  end

  test "a page whose stylesheet predates the running release loads again", %{
    conn: conn,
    path: path
  } do
    conn =
      put_connect_params(conn, %{"_track_static" => ["http://www.example.com/assets/app-old.css"]})

    assert {:error, {:redirect, %{to: "http://www.example.com" <> ^path}}} = live(conn, path)
  end

  test "a page with the running release's stylesheet stays", %{conn: conn, path: path} do
    conn =
      put_connect_params(conn, %{
        "_track_static" => ["http://www.example.com/assets/app-new.css?vsn=d"]
      })

    assert {:ok, _view, _html} = live(conn, path)
  end
end
