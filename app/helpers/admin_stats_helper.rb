# The pieces Admin Stats (admin/stats) is built from. Their styles are in admin_stats.css.
module AdminStatsHelper
  STATS_VALUE_SIZES = {
    large: "text-4xl font-semibold tracking-tight",
    medium: "text-2xl font-semibold tracking-tight",
    small: "text-lg font-semibold"
  }.freeze
  STATS_TONES = { "up" => "text-green-700", "down" => "text-red-700" }.freeze
  STATS_AXIS_FORMATS = { money: "$#,##0.##", percent: "#,##0.##'%'", count: "#,##0.##" }.freeze
  STATS_CHART_HEIGHT = 240
  # More points than this and the dots hide the line.
  STATS_CHART_MAX_POINTS = 20

  # A count with separators, or a dash when there's none.
  def stats_count(number)
    number.nil? ? "—" : number_with_delimiter(number)
  end

  # A label over its number, with a line of context under it, for a <dl>.
  def stats_metric(label, value, note: nil, size: :medium, tone: nil)
    tag.div(class: "min-w-0") do
      safe_join([
        tag.dt(label, class: "text-sm/5 font-normal text-muted"),
        tag.dd(value, class: "mt-1 tabular-nums wrap-anywhere #{STATS_VALUE_SIZES.fetch(size)} #{STATS_TONES.fetch(tone, 'text-primary')}"),
        (tag.dd(note, class: "mt-1 text-xs/4 text-subtle") if note)
      ].compact)
    end
  end

  # "+$12.00 vs last week", with only the change colored. The sign says the same without color.
  def stats_delta(dashboard, cents, context, missing:)
    return missing if cents.nil?

    change = tag.span(dashboard.format_delta(cents), class: "font-medium tabular-nums #{STATS_TONES[dashboard.delta_direction(cents)]}".strip)
    safe_join([change, " ", context])
  end

  # A number with something quieter before it, such as its share, so the numbers stay in line.
  def stats_with_meta(value, meta)
    safe_join([tag.span(meta, class: "mr-1 text-xs font-normal text-subtle"), " ", value])
  end

  # A bar for a share between 0 and 1. The number beside it says the same, so screen readers skip it.
  def stats_bar(rate)
    width = (rate.to_f.clamp(0, 1) * 100).round(1)
    tag.span(class: "stats-bar", aria: { hidden: true }) do
      tag.span(style: "width: #{width}%")
    end
  end

  # A row's name with a bar under it.
  def stats_bar_label(label, rate)
    safe_join([tag.span(label), (stats_bar(rate) if rate)])
  end

  # A table whose first column names each row and whose others hold numbers. `wide` tables fold each
  # row into a small grid on narrow screens.
  def stats_table(label, columns, rows, wide: false, empty: "Nothing to show yet.")
    return tag.p(empty, class: "px-5 py-3 text-sm text-subtle") if rows.empty?

    head = tag.thead(tag.tr(safe_join(columns.map { |column| tag.th(column, scope: "col") })))
    body = tag.tbody(safe_join(rows.map { |row| stats_table_row(columns, row) }))
    table = tag.table(head + body, class: "data-table stats-table#{' stats-table-wide' if wide}", aria: { label: label })
    tag.div(table, class: "stats-table-wrap")
  end

  # A trend's Chartkick chart, or a line saying why there's nothing to draw.
  def stats_chart(data, series:, kind: :line, unit: :count, empty: "No data yet.")
    points = (data.is_a?(Array) ? data.map { |line| line[:data].size }.max : data.size).to_i
    return tag.p(empty, class: "stats-chart-empty") if points.zero?

    public_send(:"#{kind}_chart", data, **stats_chart_options(points, series, unit))
  end

  private

  def stats_table_row(columns, row)
    name, *values = row
    cells = values.each_with_index.map { |value, index| tag.td(value, data: { label: columns[index + 1] }) }
    tag.tr(safe_join([tag.th(name, scope: "row"), *cells]))
  end

  # Chartkick's Google charts ignore `prefix` and `suffix`, so the unit goes in the axis format, which
  # tooltips follow. The scripts in admin/stats set colors for light and dark and thin out the dates.
  def stats_chart_options(points, series, unit)
    {
      id: "stats-chart-#{series.parameterize}",
      label: series,
      discrete: true,
      curve: false,
      legend: false,
      html: %(<div id="%{id}" class="stats-chart" data-points="#{points}" style="height: %{height}">%{loading}</div>),
      height: "#{STATS_CHART_HEIGHT}px",
      loading: "Loading chart…",
      library: {
        backgroundColor: "transparent",
        fontName: "Instrument Sans",
        lineWidth: 2,
        pointSize: points <= STATS_CHART_MAX_POINTS ? 5 : 0,
        chartArea: { left: 56, right: 16, top: 8, bottom: 28, height: STATS_CHART_HEIGHT - 36 },
        bar: { groupWidth: points > 40 ? "90%" : "60%" },
        hAxis: { slantedText: false, maxAlternation: 1 },
        vAxis: { format: STATS_AXIS_FORMATS.fetch(unit), gridlines: { count: 5 }, minorGridlines: { count: 0 } }
      }
    }
  end
end
