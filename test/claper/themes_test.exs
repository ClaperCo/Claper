defmodule Claper.ThemesTest do
  # Changes the :themes_dir application env.
  use ExUnit.Case, async: false

  alias Claper.Themes

  setup do
    previous = Application.get_env(:claper, :themes_dir)
    on_exit(fn -> Application.put_env(:claper, :themes_dir, previous) end)
    Application.put_env(:claper, :themes_dir, nil)
    :ok
  end

  test "lists the built-in themes in their order" do
    assert Enum.map(Themes.list(), & &1.id) ==
             ~w(dark light transparent-light transparent-dark)
  end

  test "names a theme from its header, per locale" do
    theme = Themes.get("dark")
    assert Themes.name(theme, "en") == "Dark panel"
    assert Themes.name(theme, "nl") == "Donker blok"
  end

  test "resolve/1 falls back to the default for unknown or unsafe ids" do
    assert Themes.resolve("light") == "light"
    assert Themes.resolve("gone") == Themes.default()
    assert Themes.resolve("../dark") == Themes.default()
    assert Themes.resolve(nil) == Themes.default()
  end

  @tag :tmp_dir
  test "adds themes from THEMES_DIR and lets them replace built-in ones", %{tmp_dir: dir} do
    File.write!(
      Path.join(dir, "corporate.css"),
      "/*\n * name: Corporate\n * order: 5\n */\n:root {}"
    )

    File.write!(Path.join(dir, "dark.css"), "/* name: Our dark */")
    File.write!(Path.join(dir, "Not Valid.css"), "")
    File.write!(Path.join(dir, "notes.txt"), "")
    Application.put_env(:claper, :themes_dir, dir)

    assert [%{id: "corporate", name: "Corporate"} | _] = Themes.list()
    assert Themes.get("dark").name == "Our dark"
    assert Themes.get("dark").path == Path.join(dir, "dark.css")
    refute Enum.any?(Themes.list(), &(&1.id in ["Not Valid", "notes"]))
  end

  test "a missing THEMES_DIR leaves the built-in themes" do
    Application.put_env(:claper, :themes_dir, "/nonexistent/claper-themes")
    assert length(Themes.list()) == 4
  end
end
