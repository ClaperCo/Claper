defmodule Claper.Accounts.Oidc.ClaimMappingTest do
  use ExUnit.Case, async: true

  alias Claper.Accounts.Oidc.ClaimMapping

  test "properties/0 lists the three mappable properties" do
    assert ClaimMapping.properties() == ["roles", "organization", "photo_url"]
  end

  test "value/3 reads the claim the mapping names" do
    assert ClaimMapping.value(%{"groups" => "admins"}, %{"roles" => "groups"}, "roles") ==
             "admins"
  end

  test "a mapping without the property reads nothing, even when a claim carries its name" do
    claims = %{"roles" => "admins", "groups" => "staff"}

    assert ClaimMapping.value(claims, %{"photo_url" => "picture"}, "roles") == nil
    assert ClaimMapping.value(claims, %{}, "roles") == nil
  end

  test "a claim the token does not carry reads nil" do
    assert ClaimMapping.value(%{"sub" => "sub-1"}, %{"roles" => "groups"}, "roles") == nil
  end

  test "a blank or non-string claim name reads nil" do
    claims = %{"groups" => "admins", "" => "empty", "   " => "spaces", "1" => "one"}

    for name <- [nil, "", "   ", 1, ["groups"], %{"a" => "groups"}] do
      assert ClaimMapping.value(claims, %{"roles" => name}, "roles") == nil
    end
  end

  test "a claim name is trimmed before it is read" do
    assert ClaimMapping.value(%{"groups" => "admins"}, %{"roles" => " groups "}, "roles") ==
             "admins"
  end

  test "mappings or claims that are not maps read nil" do
    assert ClaimMapping.value(%{"groups" => "admins"}, nil, "roles") == nil
    assert ClaimMapping.value(%{"groups" => "admins"}, "groups", "roles") == nil
    assert ClaimMapping.value(nil, %{"roles" => "groups"}, "roles") == nil
  end
end
