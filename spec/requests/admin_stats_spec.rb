require "rails_helper"

RSpec.describe "Admin Stats", type: :request do
  let(:page) { Capybara.string(response.body) }

  before do
    allow(AdminAccess).to receive(:passkey_required?).and_return(false)
    sign_in create(:user, admin: true, plan: "Free")
  end

  def subscriber(amount: 4, plan: "PRO Monthly PayHere")
    create(:user, plan: plan).tap { |user| create(:payment, user: user, amount: amount, date: 2.days.ago) }
  end

  def metric(label)
    page.find("dt", exact_text: label).find(:xpath, "..")
  end

  def row(table, name)
    page.find("table[aria-label='#{table}'] tbody tr", text: name)
  end

  it "keeps every section and links to each group" do
    get admin_stats_path

    expect(response).to have_http_status(:ok)
    ["Needs attention", "Decision bar", "Pricing cohorts", "Cash vs recurring", "Acquisition funnel", "Retention",
     "Loyalty milestones (past year)", "Sign-up sources", "Sign-up platform", "Email health", "MCP", "Inventory",
     "Trends"].each do |title|
      expect(page).to have_css("h2", exact_text: title)
    end
    links = page.all("nav[aria-label='On this page'] a")
    expect(links.size).to eq(6)
    links.each { |link| expect(page).to have_css(link[:href]) }
    expect(page).to have_css("form[action='#{capture_admin_stats_path}']")
    expect(page).to have_link("0 payments", href: payments_path)
  end

  it "shows ARR, progress toward the target, and the change since last week" do
    subscriber(amount: 40, plan: "PRO Yearly PayHere")
    create(:business_metric_snapshot, captured_on: 7.days.ago.to_date, arr_cents: 10_000, mrr_cents: 833)
    create(:business_metric_snapshot, captured_on: 1.day.ago.to_date, arr_cents: 3_000, mrr_cents: 250,
                                      gross_new_mrr_cents: 400, churned_mrr_cents: 100)
    get admin_stats_path

    expect(metric("ARR")).to have_text("$40.00").and have_css(".text-red-700", text: "-$60.00")
    expect(metric("MRR")).to have_text("$3.33").and have_css(".text-green-700", text: "+$0.83")
    expect(metric("Net MRR")).to have_css("dd.text-green-700", text: "+$3.00")
    expect(page).to have_css("progress[value='0.2']")
    expect(page).to have_text("$19,960.00 to go")
    expect(row("Pricing cohorts", "New yearly ($40)")).to have_css("td", exact_text: "$40.00")
    expect(row("Cash vs recurring", "Cash all time")).to have_text("$40.00")
  end

  it "shows Lifetime revenue with its purchase count and what it leaves out" do
    create(:payment, amount: 99, comments: "Stripe Lifetime from buyer@example.com", stripe_invoice_id: "in_1")
    create(:payment, amount: 0, comments: "Stripe Lifetime from other@example.com (refunded or disputed)", stripe_invoice_id: "in_2")
    create(:payment, amount: 0, comments: "Apple Lifetime (EUR 99.00)", apple_transaction_id: "a1")
    get admin_stats_path

    expect(metric("Total revenue")).to have_text("$99.00").and have_text("1 purchase")
    expect(metric("Refunded or disputed")).to have_css("dd", exact_text: "1")
    expect(metric("Other currencies")).to have_text("EUR 99.00")
  end

  it "draws each trend with its unit and name" do
    create(:entry, user: subscriber)
    create(:mcp_tool_invocation)
    create(:business_metric_snapshot, captured_on: 1.day.ago.to_date, first_entry_activation_rate: 0.5,
                                      email_sent_count: 200, email_replies_count: 50, email_reply_rate: 0.25)
    get admin_stats_path

    expect(page).to have_css(".stats-chart", count: 9)
    expect(response.body).to include('"format":"$#,##0.##"', '"label":"Signups"', "ColumnChart")
    expect(page).to have_css("figcaption li", text: "Churned MRR")
    expect(page.find("#email")).to have_text("25.0%")
    expect(row("MCP tools", "search_entries")).to have_css("td", exact_text: "1")
  end

  it "says what is missing before the first snapshot" do
    get admin_stats_path

    expect(page).to have_text("No snapshots yet")
    expect(metric("ARR")).to have_text("No snapshot from last week to compare")
    expect(metric("New MRR")).to have_text("No snapshot yet")
    expect(page).to have_text("Daily figures appear after the first snapshot.")
    expect(page).to have_text("MRR / activation history starts after the first snapshot.")
    expect(page).to have_css(".stats-chart-empty", text: "No payments in the past year.")
    expect(page).to have_no_css("h2", text: "Landing pages")
  end

  it "labels each number of a wide table for phones and escapes names" do
    create(:user, referrer: "<b>spam</b>")
    get admin_stats_path

    source = row("Sign-up sources", "<b>spam</b>")
    expect(source).to have_css("th[scope='row']", exact_text: "<b>spam</b>")
    expect(source).to have_css("td[data-label='Signups (90d)']", exact_text: "1")
    expect(source).to have_css("td[data-label='Current MRR']", exact_text: "$0.00")
  end
end
