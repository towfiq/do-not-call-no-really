defmodule DncWatchdogWeb.SettingsLiveTest do
  use DncWatchdogWeb.ConnCase

  import Phoenix.LiveViewTest

  alias DncWatchdog.Enforcement

  test "saves claimant profile", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/settings")

    assert has_element?(view, "button[type=button][phx-click=import_from_contacts]")
    assert has_element?(view, "#claimant-profile-form input[type=tel][autocomplete=tel]")
    assert has_element?(view, "details", "DNC_MY_ADDRESS")

    view
    |> form("#claimant-profile-form",
      claimant_profile: %{
        name: "Jane Doe",
        address: "123 Main",
        phone: "4155550123",
        email: "jane@example.org",
        dnc_registration_date: "2025-01-02",
        small_claims_county: "Alameda"
      }
    )
    |> render_submit()

    profile = Enforcement.get_claimant_profile()
    assert profile.name == "Jane Doe"
    assert profile.address == "123 Main"
    assert profile.phone == "4155550123"
    assert profile.email == "jane@example.org"
    assert profile.dnc_registration_date == ~D[2025-01-02]
    assert profile.small_claims_county == "Alameda"
  end

  test "links directly to both setup guides and shares the connection check", %{conn: conn} do
    {:ok, view, html} = live(conn, ~p"/settings")

    for id <- ["safari-helper", "chrome-helper"] do
      assert has_element?(view, ~s(a[href="##{id}"]))
      assert has_element?(view, "section##{id} ol")
      refute has_element?(view, "details ##{id}")
    end

    assert length(:binary.matches(html, "Browser helper connected")) == 1
    assert has_element?(view, "details", "Refresh status")
    assert has_element?(view, "details", "Fill eFileCA form")
    assert has_element?(view, "details", "It never clicks Submit")
  end

  test "shows Chrome helper install path", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/settings")
    html = view |> element("#chrome-helper") |> render()
    assert html =~ "Chrome helper"
    assert html =~ "chrome://extensions"
    assert html =~ "Load unpacked"
    assert html =~ "chrome_extension"
    assert html =~ "tylertech.cloud"
  end

  test "shows how to install the Safari helper", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/settings")
    html = view |> element("#safari-helper") |> render()
    assert html =~ "Safari helper"
    assert html =~ "/Applications/DNCWatchdogUspsHelper.app"
    assert html =~ "DNCWatchdogUspsHelper.xcodeproj"
    assert html =~ "california.tylertech.cloud"
    assert html =~ "Allow Unsigned Extensions"

    assert has_element?(
             view,
             "#safari-helper button[phx-click=open_safari_helper]",
             "Install in Safari"
           )

    assert has_element?(
             view,
             "#safari-helper details button[phx-click=open_safari_xcode]",
             "Open in Xcode"
           )
  end
end
