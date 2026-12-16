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
  Returns true when the database holds at least one provider with `active == true`.

  This reads the database only: it contacts no provider and says nothing about
  whether one is reachable.
  """
  def any_provider_enabled? do
    list_active_providers() != []
  end

  @doc """
  Returns the active provider the login page redirects to, or nil.
  """
  def auto_redirect_provider do
    Repo.one(
      from p in Provider,
        where: p.active == true and p.auto_redirect_login == true
    )
  end

  @doc """
  Returns the provider a login attempt falls back to when password login is off: the one
  `auto_redirect_provider/0` returns, else the first active one, else nil.
  """
  def login_redirect_provider do
    auto_redirect_provider() || List.first(list_active_providers())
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
    run_in_transaction(fn ->
      %Provider{}
      |> Provider.changeset(attrs)
      |> clear_other_auto_redirect()
      |> Repo.insert()
    end)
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
    run_in_transaction(fn ->
      provider
      |> Provider.changeset(attrs)
      |> clear_other_auto_redirect()
      |> Repo.update()
    end)
  end

  # At most one provider may carry the login-page redirect, so the flag is taken away
  # from the others before this one is written. The index refuses a second true that
  # another transaction commits in between; that violation reaches the caller as a
  # changeset error.
  defp clear_other_auto_redirect(%Ecto.Changeset{data: %Provider{id: id}} = changeset) do
    if Ecto.Changeset.get_field(changeset, :auto_redirect_login) == true do
      Repo.update_all(other_auto_redirect_query(id), set: [auto_redirect_login: false])
    end

    changeset
  end

  defp other_auto_redirect_query(nil),
    do: from(p in Provider, where: p.auto_redirect_login == true)

  defp other_auto_redirect_query(id),
    do: from(p in Provider, where: p.auto_redirect_login == true and p.id != ^id)

  # A caller already inside a transaction keeps it: a nested Repo.transaction is flat,
  # and a rollback inside it would abort the outer one.
  defp run_in_transaction(fun) do
    if Repo.in_transaction?(), do: fun.(), else: in_new_transaction(fun)
  end

  defp in_new_transaction(fun) do
    Repo.transaction(fn -> rollback_on_error(fun.()) end) |> unwrap_transaction()
  end

  # A failed statement leaves the transaction aborted in Postgres, so an error result
  # has to roll the transaction back instead of committing it.
  defp rollback_on_error({:error, reason}), do: Repo.rollback(reason)
  defp rollback_on_error(result), do: result

  defp unwrap_transaction({:ok, result}), do: result
  defp unwrap_transaction({:error, reason}), do: {:error, reason}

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
  True when the administrator asked for password login to be disabled and at least one
  provider is active in the database.

  The flag alone would lock the seeded administrator out, so password login only
  disappears while `any_provider_enabled?/0` is true.
  """
  def password_login_disabled? do
    Claper.Settings.disable_password_login?() and any_provider_enabled?()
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
