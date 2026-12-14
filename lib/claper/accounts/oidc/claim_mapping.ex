defmodule Claper.Accounts.Oidc.ClaimMapping do
  @moduledoc """
  Reads the identity properties of an OIDC provider out of the claims of a token.

  A provider stores one claim name per property (`%{"roles" => "groups"}`). An
  empty mapping reads nothing: the three properties stay nil, which is what an
  unconfigured provider did before the mapping was configurable.
  """

  @properties ["roles", "organization", "photo_url"]

  @doc "The properties a provider may map."
  def properties, do: @properties

  @doc """
  Returns the value of `property` in `claims`, or nil.

  A mapping without the property, a blank or non-string claim name, a claims
  map that is not a map, and a claim the token does not carry all yield nil.
  Nothing raises.
  """
  def value(claims, mappings, property) when is_map(claims) do
    case claim_name(mappings, property) do
      nil -> nil
      name -> Map.get(claims, name)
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
end
