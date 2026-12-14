defmodule Claper.SettingsTest do
  use Claper.DataCase, async: false

  alias Claper.Repo
  alias Claper.Settings
  alias Claper.Settings.GlobalConfig

  defp put_env_disable_password_login(value) do
    System.put_env("DISABLE_PASSWORD_LOGIN", to_string(value))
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

  describe "authentication switches read from the database only" do
    setup do
      disable_password_login = System.get_env("DISABLE_PASSWORD_LOGIN")
      enable_account_creation = Application.get_env(:claper, :enable_account_creation)

      on_exit(fn ->
        if disable_password_login do
          System.put_env("DISABLE_PASSWORD_LOGIN", disable_password_login)
        else
          System.delete_env("DISABLE_PASSWORD_LOGIN")
        end

        Application.put_env(:claper, :enable_account_creation, enable_account_creation)
      end)

      Repo.delete_all(
        from c in GlobalConfig,
          where: c.key in ["disable_password_login", "enable_account_creation"]
      )

      :ok
    end

    test "without a row, the environment does not drive disable_password_login" do
      put_env_disable_password_login(true)
      refute Settings.disable_password_login?()

      put_env_disable_password_login(false)
      refute Settings.disable_password_login?()

      assert Settings.get("disable_password_login") == nil
    end

    test "without a row, the environment does not drive enable_account_creation" do
      Application.put_env(:claper, :enable_account_creation, false)
      assert Settings.enable_account_creation?()

      Application.put_env(:claper, :enable_account_creation, true)
      assert Settings.enable_account_creation?()

      assert Settings.get("enable_account_creation") == nil
    end

    test "a stored disable_password_login row wins and the environment is ignored" do
      put_env_disable_password_login(true)
      {:ok, _} = Settings.set("disable_password_login", "false")
      refute Settings.disable_password_login?()

      put_env_disable_password_login(false)
      {:ok, _} = Settings.set("disable_password_login", "true")
      assert Settings.disable_password_login?()
    end

    test "a stored enable_account_creation row wins and the environment is ignored" do
      Application.put_env(:claper, :enable_account_creation, true)
      {:ok, _} = Settings.set("enable_account_creation", "false")
      refute Settings.enable_account_creation?()

      Application.put_env(:claper, :enable_account_creation, false)
      {:ok, _} = Settings.set("enable_account_creation", "true")
      assert Settings.enable_account_creation?()
    end

    test "a row cleared with clear/1 returns to the constant default, not to the environment" do
      {:ok, _} = Settings.set("disable_password_login", "true")
      {:ok, _} = Settings.set("enable_account_creation", "false")
      assert Settings.disable_password_login?()
      refute Settings.enable_account_creation?()

      # The opposite of each constant default: reading the environment would flip
      # both assertions below.
      put_env_disable_password_login(true)
      Application.put_env(:claper, :enable_account_creation, false)

      {:ok, _} = Settings.clear("disable_password_login")
      {:ok, _} = Settings.clear("enable_account_creation")

      refute Settings.disable_password_login?()
      assert Settings.enable_account_creation?()
    end

    test "seed_defaults/0 creates the other defaults but not the authentication switches" do
      Repo.delete_all(
        from c in GlobalConfig,
          where:
            c.key in [
              "transcription_enabled",
              "lti_enabled",
              "transcription_api_key",
              "transcription_default_language"
            ]
      )

      put_env_disable_password_login(true)
      Application.put_env(:claper, :enable_account_creation, false)

      Settings.seed_defaults()

      assert rows("disable_password_login") == []
      assert rows("enable_account_creation") == []

      assert Settings.get("transcription_enabled") == "false"
      assert Settings.get("lti_enabled") == "false"
      assert [%GlobalConfig{}] = rows("transcription_api_key")
      assert [%GlobalConfig{}] = rows("transcription_default_language")
    end

    test "seed_defaults/0 is idempotent and never touches a stored value" do
      {:ok, _} = Settings.set("disable_password_login", "true")
      {:ok, _} = Settings.set("enable_account_creation", "false")
      put_env_disable_password_login(false)
      Application.put_env(:claper, :enable_account_creation, true)

      Settings.seed_defaults()
      Settings.seed_defaults()

      assert [%GlobalConfig{value: "true"}] = rows("disable_password_login")
      assert [%GlobalConfig{value: "false"}] = rows("enable_account_creation")
    end

    test "after seed_defaults/0, environment variables are honoured by nothing" do
      system_env =
        Map.new(["DISABLE_PASSWORD_LOGIN", "ENABLE_ACCOUNT_CREATION"], &{&1, System.get_env(&1)})

      on_exit(fn ->
        Enum.each(system_env, fn
          {key, nil} -> System.delete_env(key)
          {key, value} -> System.put_env(key, value)
        end)
      end)

      System.put_env("DISABLE_PASSWORD_LOGIN", "true")
      System.put_env("ENABLE_ACCOUNT_CREATION", "false")
      put_env_disable_password_login(true)
      Application.put_env(:claper, :enable_account_creation, false)

      Settings.seed_defaults()

      refute Settings.disable_password_login?()
      assert Settings.enable_account_creation?()
    end
  end
end
