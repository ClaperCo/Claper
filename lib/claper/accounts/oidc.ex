defmodule Claper.Accounts.Oidc do
  @moduledoc """
  The OIDC context for authentication and provider management.
  """

  import Ecto.Query, warn: false
  alias Claper.Repo
  alias Claper.Accounts.Oidc.Provider

  @doc """
  Returns the list of oidc_providers.

  ## Examples

      iex> list_providers()
      [%Provider{}, ...]

  """
  def list_providers do
    Repo.all(Provider)
  end

  @doc """
  Returns the enabled providers, in the order they should appear on the login page.

  ## Examples

      iex> list_active_providers()
      [%Provider{}, ...]

  """
  def list_active_providers do
    from(p in Provider,
      where: p.active == true,
      order_by: [asc: p.position, asc: p.name]
    )
    |> Repo.all()
  end

  @doc """
  Gets a single enabled provider by its slug.

  Raises `Ecto.NoResultsError` if no enabled provider carries that slug.

  ## Examples

      iex> get_active_provider_by_slug!("google")
      %Provider{}

      iex> get_active_provider_by_slug!("nope")
      ** (Ecto.NoResultsError)

  """
  def get_active_provider_by_slug!(slug) when is_binary(slug) do
    Repo.one!(
      from p in Provider,
        where: p.slug == ^slug and p.active == true
    )
  end

  @doc """
  Returns true when the database holds at least one provider with `active == true`,
  or when the legacy environment configuration has `enabled: true` in
  `config :claper, :oidc` (built from `OIDC_CLIENT_ID` / `OIDC_CLIENT_SECRET` in
  `config/runtime.exs`).

  This reads configuration only: it contacts no provider and says nothing about
  whether one is reachable.
  """
  def any_provider_enabled? do
    list_active_providers() != [] or Application.get_env(:claper, :oidc)[:enabled] == true
  end

  @doc """
  Gets a single provider.

  Raises `Ecto.NoResultsError` if the Provider does not exist.

  ## Examples

      iex> get_provider!(123)
      %Provider{}

      iex> get_provider!(456)
      ** (Ecto.NoResultsError)

  """
  def get_provider!(id), do: Repo.get!(Provider, id)

  @doc """
  Gets the provider carrying a display name, or nil.

  ## Examples

      iex> get_provider_by_name("Google")
      %Provider{}

  """
  def get_provider_by_name(name) when is_binary(name) do
    Repo.get_by(Provider, name: name)
  end

  @doc """
  Creates a provider.

  ## Examples

      iex> create_provider(%{field: value})
      {:ok, %Provider{}}

      iex> create_provider(%{field: bad_value})
      {:error, %Ecto.Changeset{}}

  """
  def create_provider(attrs \\ %{}) do
    %Provider{}
    |> Provider.changeset(attrs)
    |> Repo.insert()
  end

  @doc """
  Updates a provider.

  ## Examples

      iex> update_provider(provider, %{field: new_value})
      {:ok, %Provider{}}

      iex> update_provider(provider, %{field: bad_value})
      {:error, %Ecto.Changeset{}}

  """
  def update_provider(%Provider{} = provider, attrs) do
    provider
    |> Provider.changeset(attrs)
    |> Repo.update()
  end

  @doc """
  Deletes a provider.

  ## Examples

      iex> delete_provider(provider)
      {:ok, %Provider{}}

      iex> delete_provider(provider)
      {:error, %Ecto.Changeset{}}

  """
  def delete_provider(%Provider{} = provider) do
    Repo.delete(provider)
  end

  @doc """
  True when the administrator asked for password login to be disabled and
  `any_provider_enabled?/0` is true: at least one provider with
  `active == true` in the database, or `enabled: true` in the `:oidc`
  environment configuration.

  The request is `Claper.Settings.disable_password_login?/0`: the
  `disable_password_login` database row when it exists, otherwise
  `DISABLE_PASSWORD_LOGIN` as read by `config/runtime.exs`.

  That request alone is not enough: with no active provider in the database
  and OIDC not enabled from the environment, nobody, including the seeded
  default admin, could log in.
  """
  def password_login_disabled? do
    requested?() and any_provider_enabled?()
  end

  # Raw administrator intent only: the `disable_password_login` database row when
  # it exists, otherwise DISABLE_PASSWORD_LOGIN as read by `config/runtime.exs`.
  # Do not read it directly: callers must go through `password_login_disabled?/0`,
  # which additionally requires `any_provider_enabled?/0`: at least one provider
  # with `active == true` in the database, or `enabled: true` in the `:oidc`
  # environment configuration.
  defp requested? do
    Claper.Settings.disable_password_login?()
  end

  @doc """
  Returns an `%Ecto.Changeset{}` for tracking provider changes.

  ## Examples

      iex> change_provider(provider)
      %Ecto.Changeset{data: %Provider{}}

  """
  def change_provider(%Provider{} = provider, attrs \\ %{}) do
    Provider.changeset(provider, attrs)
  end

  @doc """
  Search providers by name or issuer.

  ## Examples

      iex> search_providers("%example%")
      [%Provider{}, ...]

  """
  def search_providers(search_term) do
    from(p in Provider,
      where: ilike(p.name, ^search_term) or ilike(p.issuer, ^search_term)
    )
    |> Repo.all()
  end
end
