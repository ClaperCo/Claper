defmodule ClaperWeb.ThemeControllerTest do
  use ClaperWeb.ConnCase, async: true

  test "serves a theme as CSS", %{conn: conn} do
    conn = get(conn, ~p"/themes/light.css")
    assert response(conn, 200) =~ "--overlay-backdrop"
    assert response_content_type(conn, :css)
  end

  test "returns 404 for unknown themes and other files", %{conn: conn} do
    assert conn |> get("/themes/nope.css") |> response(404)
    assert conn |> get("/themes/dark.txt") |> response(404)
    assert conn |> get("/themes/README.md") |> response(404)
  end
end
