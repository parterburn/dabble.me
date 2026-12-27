(function(){
  // On This Day under each entry. load() gets all of them, once, to be there before one's opened, and
  // show(link, open, failed) opens or closes one. failed() hears when it can't be had: signed out
  // since, or offline.
  function otherYears(page) {
    var request;

    function load() {
      return request = request || $.get(page.dataset.onThisDay).done(function(html) {
        new DOMParser().parseFromString(html, "text/html").querySelectorAll("[data-for]").forEach(function(rows) {
          var years = document.getElementById(rows.dataset.for);
          if (years) { years.replaceChildren.apply(years, Array.from(rows.childNodes)); }
        });
      }).fail(function() { request = null; });
    }

    function show(link, open, failed) {
      var years = document.getElementById(link.getAttribute("aria-controls"));
      link.setAttribute("aria-expanded", open);
      years.hidden = !open;
      if (!open || years.hasChildNodes()) { return; }

      load().done(function() { if (!years.hasChildNodes()) { failed(); } }).fail(failed);
    }

    return { load: load, show: show };
  }

  // The Journal (entries/index). Computers with room for it have a list of the days beside the
  // entries: it marks the one being read, and a click goes to another. Up and down do too, from
  // the list. Left and right go to the entry before and after, as on an entry's own page. The entry
  // gone to has its On This Day open.
  window.DABBLE.pages.Entries_index = function(){
    var page = document.getElementById("journal");
    if (!page) { return DABBLE.photoYears(); }
    var list = page.querySelector(".s-journal-days");
    var links = Array.from(list.querySelectorAll("a[href^='#entry-']"));
    var onThisDay = otherYears(page);
    var opened = null; // the one that opened by itself
    var following = DABBLE.followPage(list, links, function(index) {
      var link = document.querySelector(links[index].hash + " .j-on-this-day[data-opens] > a");
      if (opened && opened !== link) {
        onThisDay.show(opened, false);
        opened = null;
      }
      if (!link || link.getAttribute("aria-expanded") === "true") { return; }
      opened = link;
      onThisDay.show(link, true, function() { onThisDay.show(link, false); });
    });
    if (following.shown() && page.querySelector(".j-on-this-day")) { onThisDay.load(); }

    document.addEventListener("keydown", function(event) {
      if (!following.shown()) { return; }
      var key = DABBLE.arrowKey(event);
      var from = links.indexOf(document.activeElement);
      var step;
      if (key === "ArrowUp" || key === "ArrowDown") {
        if (from < 0) { return; } // the page scrolls
        step = key === "ArrowUp" ? -1 : 1;
      } else if (key === "ArrowLeft" || key === "ArrowRight") {
        // Left is the day before, wherever that is.
        step = (key === "ArrowLeft") === (list.dataset.order === "newest") ? 1 : -1;
        from = following.current();
      } else { return; }

      if (!links[from + step]) { return; }
      event.preventDefault();
      following.go(from + step);
      if (list.contains(document.activeElement)) { links[from + step].focus({ preventScroll: true }); }
    });

    // On This Day under an entry.
    page.addEventListener("click", function(event) {
      var link = event.target.closest(".j-on-this-day > a");
      if (!link || event.metaKey || event.ctrlKey || event.shiftKey || event.altKey) { return; }
      event.preventDefault();
      onThisDay.show(link, link.getAttribute("aria-expanded") !== "true", function() {
        // Unless Write has opened in this page's place meanwhile (write_in_place.js).
        if (link.isConnected) { window.location = link.href; }
      });
    });

    // The years, where the list isn't.
    DABBLE.closingMenu(page.querySelector("details"));
  };
}());
