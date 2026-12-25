(function(){
  // Shows another month in place, so the month and year menus keep the keyboard's place, and Back
  // goes to the page the calendar was opened from.
  window.DABBLE.pages.Entries_calendar = function(){
    var page = document.getElementById("calendar");
    var latest;

    var open = function(url) {
      var request = latest = $.get(url);
      var leaving = false; // for another page, which ends the request too
      var leave = function() { leaving = true; };
      // Write can have opened in this page's place meanwhile (write_in_place.js), which stays.
      var load = function() { if (page.isConnected) { window.location = url; } };
      window.addEventListener("beforeunload", leave);
      page.setAttribute("aria-busy", "true");
      request.done(function(html) {
        if (request !== latest) { return; }
        var month = new DOMParser().parseFromString(html, "text/html").getElementById("calendar");
        if (!month) { return load(); } // signed out since
        var focused = page.contains(document.activeElement) && document.activeElement.id;
        page.innerHTML = month.innerHTML;
        if (page.isConnected) { history.replaceState(null, "", url); }
        // The arrow that was pressed is gone at the last month.
        if (focused) { (document.getElementById(focused) || document.getElementById("calendar-month")).focus(); }
      }).fail(function() {
        if (request === latest && !leaving) { load(); }
      }).always(function() {
        if (request === latest) { page.removeAttribute("aria-busy"); }
        window.removeEventListener("beforeunload", leave);
      });
    };

    page.addEventListener("click", function(event) {
      var link = event.target.closest("#calendar-previous, #calendar-next, #calendar-now");
      if (!link || event.metaKey || event.ctrlKey || event.shiftKey || event.altKey) { return; }
      event.preventDefault();
      // Until the next month shows, the arrows still go to the ones beside the last.
      if (!page.hasAttribute("aria-busy")) { open(link.href); }
    });
    page.addEventListener("change", function() {
      var month = document.getElementById("calendar-year").value + "-" + document.getElementById("calendar-month").value;
      open(window.location.pathname + "?day=" + encodeURIComponent(month));
    });
  };
}());
