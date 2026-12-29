(function(){
  // Shows another month in place, so the month and year menus keep the keyboard's place, and Back
  // goes to the page the calendar was opened from. The years down the side come along.
  window.DABBLE.pages.Entries_calendar = function(){
    var page = document.getElementById("calendar");
    var side = document.querySelector(".s-side-nav");
    var latest;
    var timer;

    var open = function(url) {
      clearTimeout(timer);
      var request = latest = $.get(url);
      var leaving = false; // for another page, which ends the request too
      var leave = function() { leaving = true; };
      // Write can have opened in this page's place meanwhile (write_in_place.js), which stays.
      var load = function() { if (page.isConnected) { window.location = url; } };
      window.addEventListener("beforeunload", leave);
      page.setAttribute("aria-busy", "true");
      request.done(function(html) {
        if (request !== latest) { return; }
        var sent = new DOMParser().parseFromString(html, "text/html");
        var month = sent.getElementById("calendar");
        if (!month) { return load(); } // signed out since
        var focused = page.contains(document.activeElement) && document.activeElement.id;
        showMonth(month);
        showYears(sent.querySelector(".s-side-nav"));
        if (page.isConnected) { history.replaceState(null, "", url); }
        // The arrow that was pressed is gone at the last month.
        if (focused && !page.contains(document.activeElement)) { (document.getElementById(focused) || document.getElementById("calendar-month")).focus(); }
        page.removeAttribute("aria-busy");
      }).fail(function(answer) {
        if (request !== latest || leaving) { return; }
        if (answer.status !== 429) { return load(); }
        // Too many months at once (rack_attack.rb), so again when it's allowed.
        timer = setTimeout(function() { open(url); }, (Number(answer.getResponseHeader("Retry-After")) || 20) * 1000);
      }).always(function() {
        window.removeEventListener("beforeunload", leave);
      });
    };

    // Everything but the menus, which stay: an iPhone's is still closing when the month arrives, and
    // a new one in its place, given the focus, opens again.
    var showMonth = function(sent) {
      var parts = sent.querySelectorAll("[data-part]");
      page.querySelectorAll("[data-part]").forEach(function(part, index) { part.replaceWith(parts[index]); });
      ["calendar-year", "calendar-month"].forEach(function(id) {
        var menu = page.querySelector("#" + id); // Write can be in the page's place
        var sentMenu = sent.querySelector("#" + id);
        var value = sentMenu.value;
        var listed = function(options) { return Array.from(options, function(option) { return option.value; }).join(); };
        if (listed(menu.options) !== listed(sentMenu.options)) { menu.innerHTML = sentMenu.innerHTML; }
        menu.value = value;
      });
    };

    var showYears = function(sent) {
      var focused = side.contains(document.activeElement) && document.activeElement.textContent;
      side.innerHTML = sent.innerHTML;
      var links = Array.from(side.querySelectorAll("a"));
      var same = focused && links.find(function(link) { return link.textContent === focused; });
      if (same) { same.focus({ preventScroll: true }); }
      DABBLE.showRow(side, links.filter(function(link) { return link.hasAttribute("aria-current"); }).pop());
    };

    var openChosen = function() {
      var month = document.getElementById("calendar-year").value + "-" + document.getElementById("calendar-month").value;
      open(window.location.pathname + "?day=" + encodeURIComponent(month));
    };

    page.addEventListener("click", function(event) {
      var link = event.target.closest("#calendar-previous, #calendar-next, #calendar-now");
      if (!link || event.metaKey || event.ctrlKey || event.shiftKey || event.altKey) { return; }
      event.preventDefault();
      // Until the next month shows, the arrows still go to the ones beside the last.
      if (!page.hasAttribute("aria-busy")) { open(link.href); }
    });
    page.addEventListener("change", openChosen);
    side.addEventListener("click", function(event) {
      var link = event.target.closest("a[href*='/calendar?day=']");
      if (!link || event.metaKey || event.ctrlKey || event.shiftKey || event.altKey) { return; }
      event.preventDefault();
      open(link.href);
    });

    // Left and right too. The menus go along with each press, and the month comes once they stop.
    document.addEventListener("keydown", function(event) {
      var step = { ArrowLeft: -1, ArrowRight: 1 }[DABBLE.arrowKey(event)];
      if (!step || !page.isConnected) { return; }
      var month = document.getElementById("calendar-month");
      var year = document.getElementById("calendar-year");
      var next = new Date(Date.UTC(year.value, month.value - 1 + step)).toISOString().slice(0, 7);
      if (step > 0 ? next > page.dataset.last : next < "1900") { return; }

      event.preventDefault();
      year.value = next.slice(0, 4);
      if (!year.value) { year.add(new Option(next.slice(0, 4), next.slice(0, 4), true, true), step > 0 ? 0 : null); } // the newest is first
      month.value = next.slice(5);
      latest = null; // not the month before it, if that's still on its way
      page.setAttribute("aria-busy", "true");
      clearTimeout(timer);
      timer = setTimeout(openChosen, 250);
    });
  };
}());
