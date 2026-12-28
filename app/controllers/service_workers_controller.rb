# /sw.js: shows the daily reminder and opens the day's entry when it's tapped. At the top of the
# site, not under /assets, because a service worker only covers the pages under its own address.
class ServiceWorkersController < ActionController::Base
  SCRIPT = Rails.root.join("app/frontend/service_worker.js")

  # Rails refuses to serve a script to a plain GET, in case it holds someone's data. This one is
  # the same for everyone.
  skip_forgery_protection

  def show
    render file: SCRIPT, content_type: "text/javascript", layout: false
  end
end
