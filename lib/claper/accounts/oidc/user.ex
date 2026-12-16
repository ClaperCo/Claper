defmodule Claper.Accounts.Oidc.User do
  use Ecto.Schema
  import Ecto.Changeset

  @type t :: %__MODULE__{
          id: integer(),
          sub: String.t(),
          name: String.t() | nil,
          email: String.t(),
          issuer: String.t(),
          provider: String.t(),
          refresh_token: String.t(),
          access_token: String.t(),
          expires_at: NaiveDateTime.t(),
          photo_url: String.t(),
          groups: {:array, :string},
          roles: :string,
          organization: String.t(),
          user_id: integer(),
          verified_at: NaiveDateTime.t() | nil,
          inserted_at: NaiveDateTime.t(),
          updated_at: NaiveDateTime.t()
        }

  @groups_max_length 255

  schema "oidc_users" do
    field :sub, :string
    field :name, :string
    field :email, :string
    field :issuer, :string
    field :provider, :string
    field :id_token, :string
    field :refresh_token, :string, redact: true
    field :access_token, :string, redact: true
    field :expires_at, :naive_datetime
    field :photo_url, :string
    field :groups, {:array, :string}
    field :roles, :string
    field :organization, :string
    field :verified_at, :naive_datetime

    belongs_to :user, Claper.Accounts.User

    timestamps()
  end

  @doc false
  def changeset(user, attrs) do
    user
    |> cast(attrs, [
      :sub,
      :name,
      :email,
      :issuer,
      :provider,
      :id_token,
      :photo_url,
      :access_token,
      :expires_at,
      :groups,
      :organization,
      :user_id,
      :roles,
      :refresh_token
    ])
    |> validate_required([:sub, :email, :issuer, :provider, :id_token, :user_id])
    # roles, organization and photo_url are varchar(255) columns. A mapped claim may be
    # arbitrarily long (it is comma-joined from a list), and Postgres would then raise an
    # uncaught error on insert/update; a changeset error is handled as a failed sign-in.
    # The count matches the column: Postgres counts characters, not graphemes or bytes.
    |> validate_length(:roles, max: 255, count: :codepoints)
    |> validate_length(:organization, max: 255, count: :codepoints)
    |> validate_length(:photo_url, max: 255, count: :codepoints)
    # groups is a varchar(255)[] column: Postgres applies the limit to every element, and
    # would raise the same uncaught error (22001). On a list, validate_length/3 counts the
    # elements rather than their characters, so each one is checked here, in codepoints.
    |> validate_groups_element_length()
    |> unique_constraint([:issuer, :sub])
  end

  defp validate_groups_element_length(changeset) do
    groups = get_field(changeset, :groups)

    if is_list(groups) && is_nil(changeset.errors[:groups]) &&
         Enum.any?(groups, &group_too_long?/1) do
      add_error(changeset, :groups, "should be at most %{count} character(s)",
        count: @groups_max_length,
        validation: :length,
        kind: :max,
        type: :string
      )
    else
      changeset
    end
  end

  defp group_too_long?(group),
    do: is_binary(group) && length(String.codepoints(group)) > @groups_max_length
end
