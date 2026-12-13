defmodule DncWatchdogWeb.CaseLiveTest do
  use DncWatchdogWeb.ConnCase

  import Phoenix.LiveViewTest
  import DncWatchdog.EnforcementFixtures

  @create_attrs %{
    status: "new",
    company_name: "some company_name",
    workflow_step: "intake",
    notes: "some notes"
  }
  @update_attrs %{
    status: "investigating",
    company_name: "some updated company_name",
    workflow_step: "triage",
    notes: "some updated notes"
  }
  @invalid_attrs %{status: "new", company_name: nil, workflow_step: "intake"}

  defp create_case(_) do
    case = case_fixture()
    communication_fixture(%{case_id: case.id, violation_status: "violation"})
    %{case: case}
  end

  describe "Index" do
    setup [:create_case]

    test "lists all cases", %{conn: conn, case: case} do
      {:ok, _index_live, html} = live(conn, ~p"/cases")

      assert html =~ "Listing Cases"
      assert html =~ case.status
      assert html =~ "$1,500.00"
      assert html =~ "Total"
    end

    test "saves new case", %{conn: conn} do
      {:ok, index_live, _html} = live(conn, ~p"/cases")

      assert index_live |> element("a", "New Case") |> render_click() =~
               "New Case"

      assert_patch(index_live, ~p"/cases/new")

      create_attrs = Map.put(@create_attrs, :company_name, "Brand New Case Co")

      assert index_live
             |> form("#case-form", case: @invalid_attrs)
             |> render_change() =~ "can&#39;t be blank"

      {:ok, view, html} =
        index_live
        |> form("#case-form", case: create_attrs)
        |> render_submit()
        |> follow_redirect(conn)

      assert html =~ "Case created successfully"
      assert has_element?(view, "h1", "Brand New Case Co")
      assert has_element?(view, "#case-overview:not([hidden])")
    end

    test "unmarked cases can be found and edited without losing list filters", %{conn: conn} do
      draft = case_fixture(%{company_name: "Unmarked Co"})
      {:ok, view, _} = live(conn, ~p"/cases?workflow=triage")
      refute has_element?(view, "#cases-#{draft.id}")
      view |> element("input[phx-click=include_unmarked]") |> render_click()
      assert has_element?(view, "#cases-#{draft.id}", "Unmarked Co")

      view |> element("#cases-#{draft.id} a", "Edit") |> render_click()
      view |> element("#case-form a", "Cancel") |> render_click()
      assert has_element?(view, "input[phx-click=include_unmarked][checked]")
      assert has_element?(view, "button.segmented-item-active", "Triage")
      view |> element("a", "Reset filters") |> render_click()
      refute has_element?(view, "#cases-#{draft.id}")
    end

    test "empty search explains recovery", %{conn: conn, case: case} do
      {:ok, view, html} = live(conn, ~p"/cases?q=no-match-here")
      assert html =~ "No cases match"
      view |> element("a", "Reset filters") |> render_click()
      assert has_element?(view, "#cases-#{case.id}")
    end

    test "updates case in listing", %{conn: conn, case: case} do
      {:ok, index_live, _html} = live(conn, ~p"/cases")

      assert index_live |> element("#cases-#{case.id} a", "Edit") |> render_click() =~
               "Edit Case"

      assert_patch(index_live, ~p"/cases/#{case}/edit")

      assert index_live
             |> form("#case-form", case: @invalid_attrs)
             |> render_change() =~ "can&#39;t be blank"

      assert index_live
             |> form("#case-form", case: @update_attrs)
             |> render_submit()

      assert_patch(index_live, ~p"/cases")

      html = render(index_live)
      assert html =~ "Case updated successfully"
      assert html =~ "investigating"
    end

    test "deletes case in listing", %{conn: conn, case: case} do
      {:ok, index_live, _html} = live(conn, ~p"/cases")

      assert index_live
             |> element("#cases-#{case.id} button[data-confirm]", "Delete")
             |> render_click()

      refute has_element?(index_live, "#cases-#{case.id}")
    end

    test "filters cases by workflow phase", %{conn: conn} do
      visible =
        case_fixture(%{company_name: "Visible Sent Co", workflow_step: "sent", status: "sent"})

      communication_fixture(%{case_id: visible.id, violation_status: "violation"})
      _hidden = case_fixture(%{company_name: "Hidden Intake Co", workflow_step: "intake"})

      {:ok, view, html} = live(conn, ~p"/cases?workflow=sent")

      assert html =~ "Visible Sent Co"
      refute html =~ "Hidden Intake Co"

      html =
        view
        |> element("button", "All")
        |> render_click()

      assert html =~ "Visible Sent Co"
      refute html =~ "Hidden Intake Co"
    end

    test "sorts and filters cases by communication count", %{conn: conn} do
      one = case_fixture(%{company_name: "One Ping Co"})
      communication_fixture(%{case_id: one.id, violation_status: "violation", body: "solo case"})

      many = case_fixture(%{company_name: "Many Ping Co"})

      for i <- 1..3 do
        communication_fixture(%{
          case_id: many.id,
          violation_status: "violation",
          body: "repeat case #{i}"
        })
      end

      {:ok, view, html} = live(conn, ~p"/cases")
      assert html =~ "One Ping Co"
      assert html =~ "Many Ping Co"

      html =
        view
        |> form("#min-comms-filter", %{"min_comms" => "2"})
        |> render_change()

      refute html =~ "One Ping Co"
      assert html =~ "Many Ping Co"

      {:ok, view, _html} = live(conn, ~p"/cases")

      html =
        view
        |> element("#sort-cases-communications")
        |> render_click()

      {many_at, _} = :binary.match(html, "Many Ping Co")
      {one_at, _} = :binary.match(html, "One Ping Co")
      assert many_at < one_at
    end

    test "shows legal entity name in Defendant column", %{conn: conn} do
      case =
        case_with_legal_entity_fixture(%{
          company_name: "Caller 9254996086"
        })

      communication_fixture(%{case_id: case.id, violation_status: "violation"})

      {:ok, _view, html} = live(conn, ~p"/cases")

      assert html =~ "Equinox Roofing LLC"
      refute html =~ "Caller 9254996086"
    end

    test "filters cases by search query", %{conn: conn} do
      match = case_fixture(%{company_name: "Searchable Widgets LLC"})
      communication_fixture(%{case_id: match.id, violation_status: "violation"})
      _other = case_fixture(%{company_name: "Unrelated Corp"})

      {:ok, view, html} = live(conn, ~p"/cases?q=widget")

      assert html =~ "Searchable Widgets LLC"
      refute html =~ "Unrelated Corp"
      assert html =~ "matching"

      html =
        view
        |> form("#cases-search", %{q: ""})
        |> render_change()

      assert html =~ "Searchable Widgets LLC"
      refute html =~ "Unrelated Corp"
    end

    test "filters cases by message body even without violations", %{conn: conn} do
      match = case_fixture(%{company_name: "Caller 6506293859"})

      communication_fixture(%{
        case_id: match.id,
        body: "Hey ELLA, this is Tina with Sandium.",
        violation_status: "excluded"
      })

      {:ok, _view, html} = live(conn, ~p"/cases?q=tina")

      assert html =~ "Caller 6506293859"
      assert html =~ "matching"
    end
  end

  describe "Show" do
    setup [:create_case]

    test "displays case", %{conn: conn, case: case} do
      {:ok, _show_live, html} = live(conn, ~p"/cases/#{case}")

      assert html =~ "Show Case"
      assert html =~ case.status
    end

    test "checklist opens a focused section and editing returns there", %{conn: conn, case: case} do
      {:ok, view, _} = live(conn, ~p"/cases/#{case}")
      assert has_element?(view, "nav[aria-label=Main] a[aria-current=page]", "Cases")
      assert has_element?(view, "#case-overview:not([hidden])")
      view |> element("#case-overview a", "Letter draft") |> render_click()
      assert_patch(view, ~p"/cases/#{case}?section=letter")
      assert has_element?(view, "#case-overview[hidden]")
      assert has_element?(view, "#case-letter:not([hidden]) #letter-draft-form")
      view |> element("a", "Edit case") |> render_click()
      refute has_element?(view, "#case-form textarea[name='case[letter_draft]']")
      view |> element("#case-form a", "Cancel") |> render_click()
      assert_patch(view, ~p"/cases/#{case}?section=letter")
      assert has_element?(view, "#case-letter:not([hidden])")
      assert has_element?(view, "#mail-tracking-section[phx-hook=UspsHelper]")
    end

    test "review updates the next task, filing actions and damages immediately", %{conn: conn} do
      case = case_fixture(%{workflow_step: "evidence_review"})
      msg = communication_fixture(%{case_id: case.id, violation_status: "pending"})
      {:ok, view, _} = live(conn, ~p"/cases/#{case}")
      refute has_element?(view, "#advance-workflow")
      view |> element("#next-task", "Review messages") |> render_click()
      assert has_element?(view, "#case-messages:not([hidden])")
      assert has_element?(view, "button[phx-click=generate_court_filing][disabled]")
      view |> element("#spam-#{msg.id}") |> render_click()
      assert DncWatchdog.Enforcement.get_communication!(msg.id).spam
      view |> element("#spam-#{msg.id}") |> render_click()
      view |> element("#violation-#{msg.id}") |> render_click()
      assert has_element?(view, "#next-task", "Add defendant address")
      assert has_element?(view, "header", "$1,500.00 trial damages")
      view |> element("a[aria-controls=case-filing]") |> render_click()
      assert has_element?(view, "#case-filing:not([hidden])", "Recommended")
      refute has_element?(view, "button[phx-click=generate_court_filing][disabled]")
      view |> element("button[phx-click=generate_court_filing]") |> render_click()
      assert has_element?(view, "#case-filing a[href$='court_filing.pdf']")
    end

    test "filing record is required before marking filed and advance needs confirmation", %{
      conn: conn
    } do
      case = case_fixture(%{workflow_step: "ready_to_file"})
      {:ok, view, _} = live(conn, ~p"/cases/#{case}")
      view |> element("#next-task", "Record court filing") |> render_click()
      assert has_element?(view, "#case-filing:not([hidden])")
      refute has_element?(view, "#advance-workflow")

      view
      |> form("#court-filing-form",
        court_filing: %{filed_at: "2026-10-01", venue: "small_claims", amount: "1500"}
      )
      |> render_submit()

      assert has_element?(view, "#advance-workflow[data-confirm]", "Mark as filed")
      assert DncWatchdog.Enforcement.get_case!(case.id).workflow_step == "ready_to_file"
    end

    test "unknown section falls back to overview and closed cases have no advance button", %{
      conn: conn
    } do
      closed = case_fixture(%{workflow_step: "archived", status: "closed"})
      {:ok, view, _} = live(conn, ~p"/cases/#{closed}?section=nonsense")
      assert has_element?(view, "#case-overview:not([hidden])")
      refute has_element?(view, "#advance-workflow")
    end

    test "selected evidence survives a section change and can be removed before saving", %{
      conn: conn,
      case: case
    } do
      {:ok, view, _} = live(conn, ~p"/cases/#{case}?section=evidence")
      assert has_element?(view, "#evidence-upload-form button[disabled]")

      file =
        file_input(view, "#evidence-upload-form", :evidence, [
          %{name: "screenshot.png", content: "test image", type: "image/png"}
        ])

      assert render_upload(file, "screenshot.png") =~ "screenshot.png"
      refute has_element?(view, "#evidence-upload-form button[disabled]")
      view |> element("a[aria-controls=case-letter]") |> render_click()
      view |> element("a[aria-controls=case-evidence]") |> render_click()
      assert has_element?(view, "#case-evidence:not([hidden])", "screenshot.png")
      view |> element("button[phx-click=cancel_evidence]") |> render_click()
      assert has_element?(view, "#evidence-upload-form button[disabled]")
    end

    test "offers a Safari reinstall when the browser helper is missing", %{
      conn: conn,
      case: case
    } do
      {:ok, view, html} = live(conn, ~p"/cases/#{case}")
      # Nothing either way until the browser has had a chance to report.
      refute html =~ "Browser helper not detected"
      refute html =~ "Browser helper connected"

      html =
        view
        |> element("#mail-tracking-section")
        |> render_hook("usps_helper_status", %{"available" => false})

      assert html =~ "Browser helper not detected"
      assert html =~ "Reinstall Safari helper"
      assert has_element?(view, "button[phx-click='open_safari_helper']")

      html =
        view
        |> element("#mail-tracking-section")
        |> render_hook("usps_helper_status", %{"available" => true})

      assert html =~ "Browser helper connected"
      refute html =~ "Reinstall Safari helper"
    end

    test "displays communications with case link", %{conn: conn, case: case} do
      {:ok, _show_live, html} = live(conn, ~p"/cases/#{case}")

      assert html =~ "communications-case-#{case.id}"
      assert html =~ case.company_name
      assert html =~ "$1,500.00"
      assert html =~ "trial damages"
    end

    test "apply_filters controls visible communications", %{conn: conn, case: case} do
      communication_fixture(%{
        case_id: case.id,
        violation_status: "excluded",
        body: "excluded msg"
      })

      communication_fixture(%{case_id: case.id, violation_status: "pending", body: "pending msg"})

      {:ok, view, html} = live(conn, ~p"/cases/#{case}")

      assert html =~ "Limited time offer"
      assert html =~ "pending msg"
      refute html =~ "excluded msg"

      html =
        view
        |> form("#case-display-filters", %{
          "filters" => %{
            "violations_only" => "true",
            "include_excluded" => "false"
          }
        })
        |> render_submit()

      assert html =~ "Limited time offer"
      refute html =~ "pending msg"
      refute html =~ "excluded msg"

      html =
        view
        |> form("#case-display-filters", %{
          "filters" => %{
            "violations_only" => "false",
            "include_excluded" => "true"
          }
        })
        |> render_submit()

      assert html =~ "Limited time offer"
      assert html =~ "pending msg"
      assert html =~ "excluded msg"
    end

    test "sorts and filters related communications by sender count", %{conn: conn, case: case} do
      communication_fixture(%{
        case_id: case.id,
        from_number: "8005559991",
        body: "repeat related one",
        violation_status: "pending"
      })

      communication_fixture(%{
        case_id: case.id,
        from_number: "8005559991",
        body: "repeat related two",
        violation_status: "pending"
      })

      {:ok, view, html} = live(conn, ~p"/cases/#{case}")
      assert html =~ "Limited time offer"
      assert html =~ "repeat related one"

      html =
        view
        |> element("#sort-case-#{case.id}-communications")
        |> render_click()

      {repeat_at, _} = :binary.match(html, "repeat related one")
      {limited_at, _} = :binary.match(html, "Limited time offer")
      assert repeat_at < limited_at

      html =
        view
        |> form("#case-display-filters", %{
          "filters" => %{
            "violations_only" => "false",
            "include_excluded" => "false",
            "min_comms" => "2"
          }
        })
        |> render_submit()

      refute html =~ "Limited time offer"
      assert html =~ "repeat related one"
      assert html =~ "repeat related two"
    end

    test "advances workflow step", %{conn: conn, case: case} do
      {:ok, view, _html} = live(conn, ~p"/cases/#{case}")

      view |> element("#advance-workflow", "Move to triage") |> render_click()
      assert has_element?(view, "#advance-workflow", "Move to evidence review")

      updated = DncWatchdog.Enforcement.get_case!(case.id)
      assert updated.workflow_step == "triage"
      assert updated.status == "investigating"
    end

    test "marks case as settled", %{conn: conn, case: case} do
      {:ok, view, html} = live(conn, ~p"/cases/#{case}")

      assert html =~ "Mark as settled"

      view |> element("button", "Mark as settled") |> render_click()

      html = render(view)
      assert html =~ "Case marked as settled"
      refute html =~ "Mark as settled"
      refute has_element?(view, "#advance-workflow")

      updated = DncWatchdog.Enforcement.get_case!(case.id)
      assert updated.workflow_step == "settled"
      assert updated.status == "settled"
    end

    test "updates case within modal", %{conn: conn, case: case} do
      {:ok, show_live, _html} = live(conn, ~p"/cases/#{case}")

      assert show_live |> element("a", "Edit case") |> render_click() =~
               "Edit Case"

      assert_patch(show_live, ~p"/cases/#{case}/show/edit")

      assert show_live
             |> form("#case-form", case: @invalid_attrs)
             |> render_change() =~ "can&#39;t be blank"

      assert show_live
             |> form("#case-form", case: @update_attrs)
             |> render_submit()

      assert_patch(show_live, ~p"/cases/#{case}")

      html = render(show_live)
      assert html =~ "Case updated successfully"
      assert html =~ "investigating"
    end

    test "saves letter draft", %{conn: conn, case: case} do
      {:ok, view, _html} = live(conn, ~p"/cases/#{case}")

      draft = "Updated demand letter body with edits."

      view |> element("a[aria-controls=case-letter]") |> render_click()
      view |> form("#letter-draft-form", letter_draft: %{body: draft}) |> render_change()
      view |> element("a[aria-controls=case-mail]") |> render_click()
      assert has_element?(view, "a[aria-controls=case-letter]", "Unsaved")
      view |> element("a[aria-controls=case-letter]") |> render_click()
      assert has_element?(view, "#letter_draft_body", draft)
      refute has_element?(view, "#case-letter a[href$='letter.pdf']")

      view
      |> form("#letter-draft-form", letter_draft: %{body: draft})
      |> render_submit()

      html = render(view)
      assert has_element?(view, "#case-letter a[href$='letter.pdf']")
      refute has_element?(view, "a[aria-controls=case-letter]", "Unsaved")
      assert html =~ "Letter draft saved. Workflow moved to draft review."
      assert html =~ draft

      updated = DncWatchdog.Enforcement.get_case!(case.id)
      assert updated.letter_draft == draft
      assert updated.workflow_step == "draft_review"
    end

    test "saves mail tracking number", %{conn: conn, case: case} do
      {:ok, view, html} = live(conn, ~p"/cases/#{case}")

      assert html =~ "Certified mail tracking"

      view
      |> form("#mail-tracking-form",
        mail_tracking: %{tracking_number: "9400 1118 9922 3197 4284 90"}
      )
      |> render_submit()

      html = render(view)
      assert html =~ "Tracking number saved"
      assert html =~ "9400111899223197428490"
      assert html =~ "Not checked yet"

      updated = DncWatchdog.Enforcement.get_case!(case.id)
      assert updated.mail_tracking_number == "9400111899223197428490"
      assert updated.mail_delivery_status == "pending"
    end

    test "refreshes mail tracking from the browser helper", %{conn: conn, case: case} do
      DncWatchdog.Enforcement.UspsBrowserHelper.reset()

      {:ok, case} =
        DncWatchdog.Enforcement.save_mail_tracking_number(case, "9400111899223197428490")

      {:ok, view, _html} = live(conn, ~p"/cases/#{case}")

      view |> element("#refresh-mail-tracking-button") |> render_click()

      html = render(view)
      assert html =~ "Waiting for browser helper"
      assert html =~ "Wait for the browser helper"
      assert_push_event(view, "open_usps_helper", %{url: url})
      assert url =~ "9400111899223197428490"

      helper_conn =
        build_conn()
        |> put_req_header("content-type", "application/json")
        |> post(
          ~p"/api/usps_helper",
          Jason.encode!(%{
            "tracking_number" => "9400111899223197428490",
            "text" => "Tracking History Your item was delivered, May 1, 2026 at 3:14 pm.",
            "summary" => "Your item was delivered, May 1, 2026 at 3:14 pm.",
            "title" => "USPS Tracking"
          })
        )

      assert json_response(helper_conn, 200)["ok"] == true

      html = wait_for_html(view, "Tracking updated")
      assert html =~ "Tracking updated"
      assert html =~ "delivered"
      assert html =~ "Save status to this case"
      assert html =~ "Close"
    end

    test "shows helper parse errors in the progress dialog", %{conn: conn, case: case} do
      DncWatchdog.Enforcement.UspsBrowserHelper.reset()

      {:ok, case} =
        DncWatchdog.Enforcement.save_mail_tracking_number(case, "9400111899223197428490")

      {:ok, view, _html} = live(conn, ~p"/cases/#{case}")

      view |> element("#refresh-mail-tracking-button") |> render_click()

      helper_conn =
        build_conn()
        |> put_req_header("content-type", "application/json")
        |> post(
          ~p"/api/usps_helper",
          Jason.encode!(%{
            "tracking_number" => "9400111899223197428490",
            "blocked" => true,
            "text" => "Access Denied",
            "summary" => "USPS blocked automated access"
          })
        )

      assert json_response(helper_conn, 422)

      html = wait_for_html(view, "Tracking check failed")
      assert html =~ "Tracking check failed"
      assert html =~ "USPS blocked"
      assert html =~ "Read tracking status"
      assert html =~ "Try headless Chrome"
    end

    test "falls back to headless Chrome from the progress panel", %{conn: conn, case: case} do
      previous = Application.get_env(:dnc_watchdog, :usps_tracking, [])

      Application.put_env(:dnc_watchdog, :usps_tracking,
        page_fetcher: DncWatchdog.Enforcement.UspsTracking.StubPageFetcher
      )

      on_exit(fn -> Application.put_env(:dnc_watchdog, :usps_tracking, previous) end)
      DncWatchdog.Enforcement.UspsBrowserHelper.reset()

      {:ok, case} =
        DncWatchdog.Enforcement.save_mail_tracking_number(case, "9400111899223197428490")

      {:ok, view, _html} = live(conn, ~p"/cases/#{case}")

      view |> element("#refresh-mail-tracking-button") |> render_click()

      helper_conn =
        build_conn()
        |> put_req_header("content-type", "application/json")
        |> post(
          ~p"/api/usps_helper",
          Jason.encode!(%{
            "tracking_number" => "9400111899223197428490",
            "blocked" => true,
            "summary" => "USPS blocked automated access"
          })
        )

      assert json_response(helper_conn, 422)

      html = wait_for_html(view, "Try headless Chrome")
      assert html =~ "Try headless Chrome"

      view |> element("#refresh-mail-tracking-headless-button") |> render_click()

      html = render_async(view)
      assert html =~ "Tracking updated"
      assert html =~ "Load USPS tracking page"
    end

    test "searches linkable cases as you type", %{conn: conn, case: case} do
      other = case_fixture(%{company_name: "Caller 8029928875"})

      {:ok, view, _html} = live(conn, ~p"/cases/#{case}")

      html =
        view
        |> form("#link-case-search", query: "8029928875")
        |> render_change()

      assert html =~ other.company_name
      assert html =~ "Case #{other.id}"
    end

    test "looks up a business phone from incoming calls and opens the state registry", %{
      conn: conn
    } do
      case =
        case_with_legal_entity_fixture(%{}, %{
          legal_name: "Pathos Communications",
          street: "600 West Chicago Ave., Suite 150",
          city: "Chicago",
          state: "IL",
          zip: "60654"
        })

      communication_fixture(%{
        case_id: case.id,
        direction: "incoming",
        from_number: "3125550199",
        violation_status: "violation"
      })

      {:ok, view, html} = live(conn, ~p"/cases/#{case}")
      assert html =~ "Look up from Secretary of State"
      assert html =~ "Person authorized to accept service"
      assert html =~ "Country"
      assert html =~ "apps.ilsos.gov"

      html = view |> element("button", "Look up from Secretary of State") |> render_click()
      assert html =~ "3125550199"

      assert_push_event(view, "open_sos_search", %{url: url})
      assert url =~ "ilsos.gov"

      html = render_async(view)
      assert html =~ "Opened Illinois Secretary of State"
    end
  end

  defp wait_for_html(view, text, attempts \\ 20) do
    html = render(view)

    cond do
      html =~ text ->
        html

      attempts <= 1 ->
        html

      true ->
        Process.sleep(25)
        wait_for_html(view, text, attempts - 1)
    end
  end
end
