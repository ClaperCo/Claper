defmodule Claper.SettingsTest do
  use Claper.DataCase, async: false

  alias Claper.Repo
  alias Claper.Settings
  alias Claper.Settings.GlobalConfig

  defp put_env_disable_password_login(value) do
    oidc = Application.get_env(:claper, :oidc) || []
    Application.put_env(:claper, :oidc, Keyword.put(oidc, :disable_password_login, value))
  end

  defp rows(key), do: Repo.all(from c in GlobalConfig, where: c.key == ^key)

  describe "get/1 with encrypted values" do
    test "decrypts values stored more than a day ago" do
      two_days_ago = System.os_time(:second) - 2 * 86_400

      # Same shape as rows written before expiry was disabled (default 1-day max_age).
      encrypted =
        Plug.Crypto.encrypt(
          ClaperWeb.Endpoint.config(:secret_key_base),
          "global_config",
          "sk-old",
          signed_at: two_days_ago
        )

      Repo.insert!(
        %GlobalConfig{key: "transcription_api_key", encrypted_value: encrypted},
        on_conflict: {:replace, [:encrypted_value, :value]},
        conflict_target: :key
      )

      assert Settings.get_transcription_api_key() == "sk-old"
    end
  end

  describe "boolean settings with environment fallback" do
    setup do
      oidc = Application.get_env(:claper, :oidc)
      enable_account_creation = Application.get_env(:claper, :enable_account_creation)

      on_exit(fn ->
        Application.put_env(:claper, :oidc, oidc)
        Application.put_env(:claper, :enable_account_creation, enable_account_creation)
      end)

      Repo.delete_all(
        from c in GlobalConfig,
          where: c.key in ["disable_password_login", "enable_account_creation"]
      )

      :ok
    end

    test "a stored disable_password_login row wins over the environment" do
      put_env_disable_password_login(true)
      {:ok, _} = Settings.set("disable_password_login", "false")
      refute Settings.disable_password_login?()

      put_env_disable_password_login(false)
      {:ok, _} = Settings.set("disable_password_login", "true")
      assert Settings.disable_password_login?()
    end

    test "without a row, disable_password_login follows the environment and is seeded" do
      put_env_disable_password_login(true)
      assert Settings.disable_password_login?()

      Settings.seed_defaults()
      assert Settings.get("disable_password_login") == "true"
      assert Settings.disable_password_login?()
    end

    test "without a row, disable_password_login keeps today's default" do
      # config/runtime.exs reads DISABLE_PASSWORD_LOGIN with the default "false",
      # so an installation that sets nothing keeps its previous behaviour. With no
      # stored row the accessor returns that environment value: there is no third
      # source of truth.
      put_env_disable_password_login(false)

      refute Settings.disable_password_login?()
    end

    test "a stored enable_account_creation row wins over the environment" do
      Application.put_env(:claper, :enable_account_creation, true)
      {:ok, _} = Settings.set("enable_account_creation", "false")
      refute Settings.enable_account_creation?()

      Application.put_env(:claper, :enable_account_creation, false)
      {:ok, _} = Settings.set("enable_account_creation", "true")
      assert Settings.enable_account_creation?()
    end

    test "without a row, enable_account_creation follows the environment and is seeded" do
      Application.put_env(:claper, :enable_account_creation, false)
      refute Settings.enable_account_creation?()

      Settings.seed_defaults()
      assert Settings.get("enable_account_creation") == "false"
      refute Settings.enable_account_creation?()
    end

    test "without a row, enable_account_creation keeps today's default" do
      # config/runtime.exs reads ENABLE_ACCOUNT_CREATION with the default "true".
      Application.put_env(:claper, :enable_account_creation, true)

      assert Settings.enable_account_creation?()
    end

    test "seed_defaults/0 is idempotent" do
      put_env_disable_password_login(true)
      Application.put_env(:claper, :enable_account_creation, false)

      Settings.seed_defaults()
      Settings.seed_defaults()

      assert [%GlobalConfig{value: "true"}] = rows("disable_password_login")
      assert [%GlobalConfig{value: "false"}] = rows("enable_account_creation")
    end

    test "seed_defaults/0 never overwrites a stored value" do
      put_env_disable_password_login(true)
      Application.put_env(:claper, :enable_account_creation, true)
      {:ok, _} = Settings.set("disable_password_login", "false")
      {:ok, _} = Settings.set("enable_account_creation", "false")

      Settings.seed_defaults()

      assert [%GlobalConfig{value: "false"}] = rows("disable_password_login")
      assert [%GlobalConfig{value: "false"}] = rows("enable_account_creation")
    end

    test "a row cleared with clear/1 falls back to the environment" do
      put_env_disable_password_login(true)
      Application.put_env(:claper, :enable_account_creation, false)
      {:ok, _} = Settings.set("disable_password_login", "false")
      {:ok, _} = Settings.set("enable_account_creation", "true")

      {:ok, _} = Settings.clear("disable_password_login")
      {:ok, _} = Settings.clear("enable_account_creation")

      assert Settings.disable_password_login?()
      refute Settings.enable_account_creation?()
    end
  end
end
