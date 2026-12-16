defmodule Claper.Accounts.Oidc.Provider do
  use Ecto.Schema
  import Ecto.Changeset

  alias Claper.Accounts.Oidc.ClaimMapping

  @type t :: %__MODULE__{
          id: integer(),
          name: String.t(),
          slug: String.t(),
          issuer: String.t(),
          client_id: String.t(),
          client_secret: String.t(),
          redirect_uri: String.t(),
          scope: String.t(),
          active: boolean(),
          trust_email_verified: boolean(),
          auto_redirect_login: boolean(),
          position: integer(),
          logo_url: String.t() | nil,
          response_type: String.t(),
          response_mode: String.t(),
          claim_mappings: map(),
          inserted_at: NaiveDateTime.t(),
          updated_at: NaiveDateTime.t()
        }

  schema "oidc_providers" do
    field :name, :string
    field :slug, :string
    field :issuer, :string
    field :client_id, :string
    field :client_secret, :string, redact: true
    field :redirect_uri, :string
    field :scope, :string, default: "openid email profile"
    field :active, :boolean, default: true
    field :trust_email_verified, :boolean, default: false
    field :auto_redirect_login, :boolean, default: false
    field :position, :integer, default: 0
    field :logo_url, :string
    field :response_type, :string, default: "code"
    field :response_mode, :string, default: "query"
    field :claim_mappings, :map, default: %{}

    # The admin form edits the mapping through one text box per property; the
    # stored form stays the map.
    field :claim_roles, :string, virtual: true
    field :claim_organization, :string, virtual: true
    field :claim_photo_url, :string, virtual: true

    timestamps()
  end

  @claim_fields %{
    "roles" => :claim_roles,
    "organization" => :claim_organization,
    "photo_url" => :claim_photo_url
  }

  @doc """
  A changeset for creating or updating an OIDC provider.
  """
  def changeset(provider, attrs) do
    provider
    |> cast(attrs, [
      :name,
      :slug,
      :issuer,
      :client_id,
      :client_secret,
      :redirect_uri,
      :scope,
      :active,
      :trust_email_verified,
      :auto_redirect_login,
      :position,
      :logo_url,
      :response_type,
      :response_mode,
      :claim_mappings
    ])
    # An empty text box is kept as "" so that clearing a field is told apart
    # from leaving it out of the attributes.
    |> cast(attrs, [:claim_roles, :claim_organization, :claim_photo_url], empty_values: [])
    |> seed_claim_fields()
    |> put_claim_mappings(attrs)
    |> validate_claim_mappings()
    |> put_slug()
    |> validate_required([:name, :slug, :issuer, :client_id, :client_secret, :redirect_uri])
    |> validate_format(:slug, ~r/^[a-z0-9]+(-[a-z0-9]+)*$/,
      message: "must contain lowercase letters, digits and single hyphens"
    )
    # /users/auth/confirm and /users/auth/confirm/:token are literal routes above the
    # /users/auth/:provider wildcard, so a provider slugged "confirm" would be unreachable.
    |> validate_exclusion(:slug, ["confirm"], message: "is reserved")
    |> validate_format(:issuer, ~r/^https?:\/\//, message: "must start with http:// or https://")
    |> validate_format(:redirect_uri, ~r/^https?:\/\//,
      message: "must start with http:// or https://"
    )
    |> validate_number(:position, greater_than_or_equal_to: 0)
    |> unique_constraint(:slug)
    |> unique_constraint(:issuer)
    |> unique_constraint(:auto_redirect_login,
      name: :oidc_providers_auto_redirect_login_index,
      message: "is already enabled on another provider"
    )
  end

  # Fills each claim field the caller did not supply from the mapping, so the
  # form shows the stored mapping and an update that leaves the fields out keeps it.
  defp seed_claim_fields(changeset) do
    mappings = get_field(changeset, :claim_mappings) || %{}
    mappings = if is_map(mappings), do: mappings, else: %{}

    Enum.reduce(@claim_fields, changeset, fn {property, field}, cs ->
      if get_change(cs, field) == nil do
        put_change(cs, field, claim_field_value(Map.get(mappings, property)))
      else
        cs
      end
    end)
  end

  defp claim_field_value(value) when is_binary(value), do: value
  defp claim_field_value(_value), do: ""

  # A caller that passes the map itself keeps it as given; otherwise the map is
  # rebuilt from the claim fields, leaving out the blank ones.
  defp put_claim_mappings(changeset, attrs) do
    if Map.has_key?(attrs, "claim_mappings") or Map.has_key?(attrs, :claim_mappings) do
      changeset
    else
      mappings =
        for {property, field} <- @claim_fields,
            value = get_field(changeset, field),
            is_binary(value),
            trimmed = String.trim(value),
            trimmed != "",
            into: %{},
            do: {property, trimmed}

      put_change(changeset, :claim_mappings, mappings)
    end
  end

  defp validate_claim_mappings(changeset) do
    case get_field(changeset, :claim_mappings) do
      nil ->
        put_change(changeset, :claim_mappings, %{})

      mappings when is_map(mappings) ->
        Enum.reduce(mappings, changeset, &validate_claim_mapping/2)

      _ ->
        add_error(changeset, :claim_mappings, "is invalid")
    end
  end

  defp validate_claim_mapping({property, name}, changeset) do
    cond do
      property not in ClaimMapping.properties() ->
        add_error(changeset, :claim_mappings, "unknown property %{property}",
          property: property_label(property)
        )

      not is_binary(name) ->
        add_error(changeset, :claim_mappings, "the claim name for %{property} must be a string",
          property: property
        )

      String.trim(name) == "" ->
        add_error(changeset, :claim_mappings, "the claim name for %{property} cannot be blank",
          property: property
        )

      true ->
        changeset
    end
  end

  defp property_label(property) when is_binary(property), do: property
  defp property_label(property), do: inspect(property)

  @doc """
  Derives the slug from the display name when the caller did not set one.
  """
  def put_slug(changeset) do
    case {get_field(changeset, :slug), get_field(changeset, :name)} do
      {slug, _name} when is_binary(slug) and slug != "" ->
        changeset

      {_slug, name} when is_binary(name) ->
        put_change(changeset, :slug, slugify(name))

      _ ->
        changeset
    end
  end

  @doc """
  Turns a display name into a URL-safe identifier.
  """
  def slugify(name) do
    name
    |> to_string()
    |> String.downcase()
    |> String.replace(~r/[^a-z0-9]+/, "-")
    |> String.trim("-")
  end
end
