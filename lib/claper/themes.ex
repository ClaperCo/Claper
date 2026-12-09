defmodule Claper.Themes do
  @moduledoc """
  Presenter themes: plain CSS files that style the interaction overlays (poll,
  quiz, word cloud) on the presenter screen.

  Built-in themes live in `priv/themes`. More can be dropped in the directory
  named by the `THEMES_DIR` environment variable; a file there with the same
  name as a built-in one replaces it. See `priv/themes/README.md`.

  A theme's display name comes from its header comment:

      /*
       * name: Dark panel
       * name.nl: Donker blok
       * order: 10
       */
  """

  @default "dark"
  @id_format ~r/\A[a-z0-9][a-z0-9_-]{0,63}\z/
  @header_bytes 2048

  defstruct [:id, :name, :names, :order, :path]

  @type t :: %__MODULE__{
          id: String.t(),
          name: String.t(),
          names: %{String.t() => String.t()},
          order: integer(),
          path: String.t()
        }

  @doc "The theme used when none is chosen or the chosen one is gone."
  def default, do: @default

  @doc "All themes, sorted by their `order` and then by name."
  @spec list() :: [t()]
  def list do
    dirs()
    |> Enum.flat_map(&themes_in/1)
    # Later directories win: a custom theme replaces a built-in one of the same id.
    |> Map.new(&{&1.id, &1})
    |> Map.values()
    |> Enum.sort_by(&{&1.order, &1.name})
  end

  @doc "Finds a theme by id."
  @spec get(String.t() | nil) :: t() | nil
  def get(id) when is_binary(id) do
    if Regex.match?(@id_format, id), do: Enum.find(list(), &(&1.id == id))
  end

  def get(_), do: nil

  @doc "The id to use for `id`: itself when that theme exists, otherwise the default."
  @spec resolve(String.t() | nil) :: String.t()
  def resolve(id) do
    case get(id) do
      %__MODULE__{id: id} -> id
      nil -> @default
    end
  end

  @doc "The name of a theme in the given locale, falling back to its plain name."
  @spec name(t(), String.t() | nil) :: String.t()
  def name(%__MODULE__{names: names, name: name}, locale) do
    Map.get(names, locale) || name
  end

  defp dirs do
    builtin = Application.app_dir(:claper, "priv/themes")

    case Application.get_env(:claper, :themes_dir) do
      dir when is_binary(dir) and dir != "" -> [builtin, dir]
      _ -> [builtin]
    end
  end

  defp themes_in(dir) do
    case File.ls(dir) do
      {:ok, files} ->
        for file <- files,
            Path.extname(file) == ".css",
            id = Path.rootname(file),
            Regex.match?(@id_format, id),
            path = Path.join(dir, file),
            File.regular?(path) do
          from_header(id, path)
        end

      {:error, _} ->
        []
    end
  end

  defp from_header(id, path) do
    fields = path |> read_header() |> parse_header()

    names =
      for {"name." <> locale, value} <- fields, into: %{}, do: {locale, value}

    order =
      case Integer.parse(Map.get(fields, "order", "")) do
        {n, _} -> n
        :error -> 1000
      end

    %__MODULE__{
      id: id,
      name: Map.get(fields, "name", id),
      names: names,
      order: order,
      path: path
    }
  end

  defp read_header(path) do
    case File.open(path, [:read, :utf8], &IO.read(&1, @header_bytes)) do
      {:ok, data} when is_binary(data) -> data
      _ -> ""
    end
  end

  # Reads `key: value` lines from the first comment of the file.
  defp parse_header(text) do
    case Regex.run(~r{\A\s*/\*(.*?)\*/}s, text) do
      [_, comment] ->
        for line <- String.split(comment, "\n"),
            [_, key, value] <- [Regex.run(~r/^\s*\*?\s*([a-zA-Z_.-]+)\s*:\s*(.+?)\s*$/, line)],
            into: %{} do
          {String.downcase(key), value}
        end

      nil ->
        %{}
    end
  end
end
