defmodule Claper.RuntimeConfigTest do
  use ExUnit.Case, async: false

  @moduletag :tmp_dir

  setup %{tmp_dir: tmp_dir} do
    keys = ~w(CONFIG_DIR DISABLE_PASSWORD_LOGIN ENABLE_ACCOUNT_CREATION EVENT_INACTIVITY_DAYS
              OIDC_CLIENT_ID OIDC_CLIENT_SECRET OIDC_TRUST_EMAIL_VERIFIED)
    original_env = Map.new(keys, &{&1, System.get_env(&1)})

    on_exit(fn ->
      File.rm_rf!(tmp_dir)

      for {key, value} <- original_env do
        if is_nil(value), do: System.delete_env(key), else: System.put_env(key, value)
      end
    end)

    System.put_env("CONFIG_DIR", tmp_dir)
    for key <- keys, key != "CONFIG_DIR", do: System.delete_env(key)
    :ok
  end

  test "events are only terminated for inactivity once EVENT_INACTIVITY_DAYS is set" do
    assert read_claper_config()[:events][:inactivity_days] == 0

    System.put_env("EVENT_INACTIVITY_DAYS", "14")
    assert read_claper_config()[:events][:inactivity_days] == 14
  end

  test "the environment no longer carries the OIDC provider" do
    System.put_env(%{
      "OIDC_CLIENT_ID" => "test-client",
      "OIDC_CLIENT_SECRET" => "test-secret",
      "OIDC_TRUST_EMAIL_VERIFIED" => "true"
    })

    config = read_claper_config()

    refute Keyword.has_key?(config, :oidc)
  end

  test "the environment no longer carries the password login switch" do
    System.put_env("DISABLE_PASSWORD_LOGIN", "true")
    refute Keyword.has_key?(read_claper_config(), :disable_password_login)
  end

  test "the environment no longer carries the account creation switch" do
    System.put_env("ENABLE_ACCOUNT_CREATION", "true")
    refute Keyword.has_key?(read_claper_config(), :enable_account_creation)
  end

  defp read_claper_config do
    Config.Reader.read!(Path.expand("../../config/runtime.exs", __DIR__), env: :test)[:claper]
  end
end
