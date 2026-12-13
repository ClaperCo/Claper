defmodule Claper.RuntimeConfigTest do
  use ExUnit.Case, async: false

  import ExUnit.CaptureIO

  @moduletag :tmp_dir

  setup %{tmp_dir: tmp_dir} do
    keys = ~w(CONFIG_DIR OIDC_CLIENT_ID OIDC_CLIENT_SECRET DISABLE_PASSWORD_LOGIN
              ENABLE_ACCOUNT_CREATION OIDC_TRUST_EMAIL_VERIFIED EVENT_INACTIVITY_DAYS)
    original_env = Map.new(keys, &{&1, System.get_env(&1)})

    on_exit(fn ->
      File.rm_rf!(tmp_dir)

      for {key, value} <- original_env do
        if is_nil(value), do: System.delete_env(key), else: System.put_env(key, value)
      end
    end)

    System.put_env(%{
      "CONFIG_DIR" => tmp_dir,
      "OIDC_CLIENT_ID" => "test-client",
      "OIDC_CLIENT_SECRET" => "test-secret"
    })

    System.delete_env("DISABLE_PASSWORD_LOGIN")
    System.delete_env("ENABLE_ACCOUNT_CREATION")
    System.delete_env("OIDC_TRUST_EMAIL_VERIFIED")
    System.delete_env("EVENT_INACTIVITY_DAYS")
    :ok
  end

  test "events are only terminated for inactivity once EVENT_INACTIVITY_DAYS is set" do
    assert read_claper_config()[:events][:inactivity_days] == 0

    System.put_env("EVENT_INACTIVITY_DAYS", "14")
    assert read_claper_config()[:events][:inactivity_days] == 14
  end

  test "provider email verification is only trusted when explicitly enabled" do
    refute read_oidc_config()[:trust_email_verified]

    for {value, trusted} <- [
          {"false", false},
          {"", false},
          {"yes", false},
          {"1", false},
          {"true", true},
          {" TRUE ", true}
        ] do
      System.put_env("OIDC_TRUST_EMAIL_VERIFIED", value)
      assert read_oidc_config()[:trust_email_verified] == trusted
    end
  end

  test "the environment no longer carries the password login switch" do
    System.put_env("DISABLE_PASSWORD_LOGIN", "true")

    warning =
      capture_io(:stderr, fn ->
        oidc = read_oidc_config()
        assert oidc[:enabled]
        refute Keyword.has_key?(oidc, :disable_password_login)
      end)

    assert warning == ""
  end

  test "the environment no longer carries the account creation switch" do
    System.put_env("ENABLE_ACCOUNT_CREATION", "true")
    refute Keyword.has_key?(read_claper_config(), :enable_account_creation)
  end

  for key <- ~w(OIDC_CLIENT_ID OIDC_CLIENT_SECRET), value <- [nil, "", " \t "] do
    test "OIDC stays disabled when #{key}=#{inspect(value)}" do
      if is_nil(unquote(value)),
        do: System.delete_env(unquote(key)),
        else: System.put_env(unquote(key), unquote(value))

      refute read_oidc_config()[:enabled]
    end
  end

  test "empty secret files override environment credentials", %{tmp_dir: tmp_dir} do
    File.write!(Path.join(tmp_dir, "OIDC_CLIENT_ID"), "")
    File.write!(Path.join(tmp_dir, "OIDC_CLIENT_SECRET"), "\n")

    refute read_oidc_config()[:enabled]
  end

  defp read_oidc_config, do: read_claper_config()[:oidc]

  defp read_claper_config do
    Config.Reader.read!(Path.expand("../../config/runtime.exs", __DIR__), env: :test)[:claper]
  end
end
