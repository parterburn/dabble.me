# Stats, and the year's card beside Today.
module StatsHelper
  # The days of a year for entries/_contribution_graph. streak: how many days in a row had an entry
  # when this one did.
  def contribution_calendar_data(entries, year)
    written = entries.pluck(:date).to_set(&:to_date)
    days = (Date.new(year.to_i, 1, 1)..Date.new(year.to_i, 12, 31)).to_a
    days.chunk_while { |day, next_day| written.include?(day) == written.include?(next_day) }.flat_map do |run|
      has_entry = written.include?(run.first)
      run.map { |date| { date: date, has_entry: has_entry, day: date.yday, streak: has_entry ? run.size : 0 } }
    end
  end

  # A number in large type, with what it counts under it, for a <dl> (Stats).
  def stat(number, label)
    tag.div(class: "flex min-w-16 flex-1 flex-col-reverse justify-end") do
      tag.dt(label, class: "text-sm font-normal text-subtle") + tag.dd(number, class: "font-serif text-[32px]/tight")
    end
  end
end
