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

  describe "a multi-valued claim" do
    defp roles(value),
      do: ClaimMapping.value(%{"groups" => value}, %{"roles" => "groups"}, "roles")

    test "a list of strings is joined with commas" do
      assert ClaimMapping.value(
               %{"groups" => ["admin", "user"]},
               %{"roles" => "groups"},
               "roles"
             ) == "admin,user"
    end

    test "a single-element list yields its element, and elements are trimmed" do
      assert roles(["admin"]) == "admin"
      assert roles([" admin "]) == "admin"
      assert roles([" admin ", "user  "]) == "admin,user"
    end

    test "blank elements are dropped, and a list with no non-blank string reads nil" do
      assert roles(["admin", "", "  ", "user"]) == "admin,user"
      assert roles([]) == nil
      assert roles(["", "  "]) == nil
    end

    test "a non-string element is dropped and the remaining strings are kept" do
      assert roles(["admin", %{}]) == "admin"
      assert roles([1, "admin", nil, true, ["x"], "user"]) == "admin,user"
    end

    test "a list of non-strings reads nil" do
      assert roles([1, 2]) == nil
      assert roles([true]) == nil
      assert roles([["a"]]) == nil
      assert roles([nil]) == nil
    end

    test "an improper list does not raise" do
      assert roles(["admin" | "user"]) == "admin"
    end
  end

  describe "a claim value that is neither a string nor a list" do
    test "a string is returned unchanged" do
      assert ClaimMapping.value(%{"groups" => " admins "}, %{"roles" => "groups"}, "roles") ==
               " admins "
    end

    test "an integer, a float, a boolean, a map, a tuple and a pid read nil" do
      for value <- [42, 4.2, true, false, %{"a" => "b"}, {"admin"}, self()] do
        assert ClaimMapping.value(%{"groups" => value}, %{"roles" => "groups"}, "roles") == nil
      end
    end

    test "a list claim still reads nothing when the claims or mappings are not maps" do
      assert ClaimMapping.value(nil, %{"roles" => "groups"}, "roles") == nil
      assert ClaimMapping.value(%{"groups" => ["admin"]}, nil, "roles") == nil
      assert ClaimMapping.value(%{"groups" => ["admin"]}, "groups", "roles") == nil
      assert ClaimMapping.value(["groups"], %{"roles" => "groups"}, "roles") == nil
    end
  end
end
