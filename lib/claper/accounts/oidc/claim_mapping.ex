defmodule Claper.Accounts.Oidc.ClaimMapping do
  @moduledoc """
  Reads the identity properties of an OIDC provider out of the claims of a token.

  A provider stores one claim name per property (`%{"roles" => "groups"}`). An
  empty mapping reads nothing: the three properties stay nil, which is what an
  unconfigured provider did before the mapping was configurable.

  The three properties are single-string columns of the identity. A claim the
  provider sends as a list (Keycloak, Okta and Entra send `groups` that way) is
  therefore scalarized: its string elements are trimmed, the blank ones are
  dropped, and the rest are joined with commas. Storing the list raw would make
  the identity changeset invalid and the sign-in fail. A claim of any other type
  reads nothing, for the same reason.
  """

  @properties ["roles", "organization", "photo_url"]

  @doc "The properties a provider may map."
  def properties, do: @properties

  @doc """
  Returns the value of `property` in `claims`, or nil.

  A mapping without the property, a blank or non-string claim name, a claims
  map that is not a map, and a claim the token does not carry all yield nil.

  A string claim is returned unchanged. A list claim keeps only its string
  elements, trims each, drops the blank ones and joins the rest with commas;
  a list with nothing left reads nil. Any value that is not a string or a list
  of strings reads nil. The three properties are stored in single-string
  columns, so a multi-valued claim is scalarized here instead of being stored
  raw and rejected by the identity changeset. Nothing raises.
  """
  def value(claims, mappings, property) when is_map(claims) do
    case claim_name(mappings, property) do
      nil -> nil
      name -> claims |> Map.get(name) |> scalar()
    end
  end

  def value(_claims, _mappings, _property), do: nil

  defp claim_name(mappings, property) when is_map(mappings) do
    case Map.get(mappings, property) do
      name when is_binary(name) ->
        case String.trim(name) do
          "" -> nil
          trimmed -> trimmed
        end

      _ ->
        nil
    end
  end

  defp claim_name(_mappings, _property), do: nil

  defp scalar(value) when is_binary(value), do: value
  defp scalar(values) when is_list(values), do: values |> strings() |> join()
  defp scalar(_value), do: nil

  # Walks the list by hand so that an improper tail is ignored instead of raising.
  defp strings([value | rest]) when is_binary(value) do
    case String.trim(value) do
      "" -> strings(rest)
      trimmed -> [trimmed | strings(rest)]
    end
  end

  defp strings([_value | rest]), do: strings(rest)
  defp strings(_tail), do: []

  defp join([]), do: nil
  defp join(values), do: Enum.join(values, ",")
end
