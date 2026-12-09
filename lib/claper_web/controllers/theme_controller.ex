defmodule ClaperWeb.ThemeController do
  use ClaperWeb, :controller

  alias Claper.Themes

  @doc "Serves the CSS of a presenter theme."
  def show(conn, %{"file" => file}) do
    with ".css" <- Path.extname(file),
         %Themes{path: path} <- Themes.get(Path.rootname(file)) do
      conn
      |> put_resp_content_type("text/css")
      |> put_resp_header("cache-control", "public, max-age=300")
      |> send_file(200, path)
    else
      _ -> send_resp(conn, 404, "")
    end
  end
end
