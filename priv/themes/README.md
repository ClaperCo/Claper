# Presenter themes

A theme sets the colours of the interaction overlays on the presenter screen:
the poll, quiz and word cloud shown over the slides. The presenter picks one
per presentation under **Presentation Settings → Interaction style**.

A theme is a single CSS file. No build step and no Elixir are needed.

## Adding a theme

1. Copy one of the files in this directory, e.g. `transparent-light.css`.
2. Name it `<id>.css`, where `<id>` is lowercase letters, digits, `-` or `_`.
3. Change the header and the colours.
4. Put it in the directory named by the `THEMES_DIR` environment variable.
   It shows up in the menu right away; reload the presenter screen to see
   changes to a file it already uses.

A file in `THEMES_DIR` with the same name as a built-in theme replaces it.
To ship a theme with the app itself, add it to `priv/themes` instead.

## Header

The first comment of the file names the theme:

```css
/*
 * name: Corporate blue
 * name.nl: Huisstijl blauw
 * order: 50
 */
```

- `name`: shown in the menu; `name.<locale>` for other languages (`nl`, `fr`, `de`, …).
- `order`: position in the menu, lowest first. Built-in themes use 10–40.

## Variables

Set these on `:root`. Any you leave out keep the dark default.

| Variable | Used for |
| --- | --- |
| `--overlay-backdrop` | Panel behind the overlay. `transparent` shows the slide. |
| `--overlay-title` | Question / title text. |
| `--overlay-text` | Other text (quiz score, labels). |
| `--overlay-halo` | `text-shadow` around title and text, to keep it readable on a busy slide. `none` for no halo. |
| `--overlay-divider` | Line under the word cloud title. |
| `--overlay-bar` | Background of a poll or quiz answer bar. |
| `--overlay-bar-text` | Text on the answer bars. |
| `--overlay-bar-fill` | The part of a poll bar that shows the percentage. |
| `--overlay-correct` | Quiz answer marked correct. |
| `--word-cloud-colors` | Comma-separated colours for words. Neighbouring words always get different ones, so give at least 6. |
| `--word-cloud-halo` | `text-shadow` around words. |

Use `em` in halos so they grow with the text, with `max(1px, …)` so small
words keep one. The overlays also carry these classes, for themes that need
more than colours: `.overlay`, `.overlay-title`, `.overlay-text`,
`.overlay-divider`, `.overlay-bar`, `.overlay-bar-fill`, `.overlay-bar-correct`,
`.word-cloud-word`. The presenter root has `data-overlay-theme="<id>"`.

## Checking a theme

Open a presentation, start a poll and a word cloud, and look at the presenter
screen on both a dark and a white slide. Text should stay readable on both,
or the theme's name should say which slides it is for.
