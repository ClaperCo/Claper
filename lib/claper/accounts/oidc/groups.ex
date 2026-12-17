defmodule Claper.Accounts.Oidc.Groups do
  @moduledoc """
  Reads the `groups` claim of a token into the list of strings an identity stores.

  The `groups` column of the identity is an array of strings, but the claim is
  whatever the provider sends: a list for most, a plain string for a provider that
  flattens a single group, or a list holding something other than strings. The
  value is normalized here, where the claim is read, rather than by the identity
  changeset: the changeset would reject the whole identity over it, and a sign-in
  would fail because of an attribute it does not depend on.
  """

  @doc """
  Returns the groups in `value` as a list of strings, or nil.

  A string is trimmed and becomes a one-element list; a blank one reads nil. A
  list keeps only its string elements, in order, trims each and drops the blank
  ones; a list with nothing left reads `[]`. An improper tail is not an element
  and is ignored. Any other value, nil included, reads nil.

  The function is total: it accepts any term and nothing raises.
  """
  def normalize(value) when is_binary(value) do
    case String.trim(value) do
      "" -> nil
      trimmed -> [trimmed]
    end
  end

  def normalize(values) when is_list(values), do: strings(values)
  def normalize(_value), do: nil

  # Walks the list by hand so that an improper tail is ignored instead of raising.
  defp strings([value | rest]) when is_binary(value) do
    case String.trim(value) do
      "" -> strings(rest)
      trimmed -> [trimmed | strings(rest)]
    end
  end

  defp strings([_value | rest]), do: strings(rest)
  defp strings(_tail), do: []
end
