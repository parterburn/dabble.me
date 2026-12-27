(function(){
  // Shows or hides what's in On This Day under an entry. The first time, that comes from the entry's
  // own page. failed() hears when it can't: signed out since, or offline.
  function showOtherYears(link, open, failed) {
    var years = document.getElementById(link.getAttribute("aria-controls"));
    link.setAttribute("aria-expanded", open);
    years.hidden = !open;
    if (!open || years.hasChildNodes()) { return; }

    $.get(link.href).done(function(html) {
      var section = new DOMParser().parseFromString(html, "text/html").querySelector("[aria-labelledby='other-years']");
      if (!section) { return failed(); }
      section.querySelector("#other-years").remove();
      years.replaceChildren.apply(years, Array.from(section.childNodes));
    }).fail(failed);
  }

  // Opens On This Day under the entry that's gone to from the list, or with the arrow keys, once they
  // stop there, and closes the one it opened before.
  function openingOtherYears() {
    var LIMIT = 10; // in 20 seconds. An address gets 20 of any page (rack_attack.rb).
    var asked = [];
    var opened = null;
    var timer;

    return function(entry) {
      var link = entry.querySelector(".j-on-this-day[data-opens] > a");
      clearTimeout(timer);
      if (opened && opened !== link) {
        showOtherYears(opened, false);
        opened = null;
      }
      if (!link || link.getAttribute("aria-expanded") === "true") { return; }

      var here = document.getElementById(link.getAttribute("aria-controls")).hasChildNodes(); // from before
      var wait = here ? 0 : 20000 - (Date.now() - (asked[asked.length - LIMIT] || 0));
      timer = setTimeout(function() {
        if (!here) { asked.push(Date.now()); }
        opened = link;
        showOtherYears(link, true, function() { showOtherYears(link, false); });
      }, Math.max(250, wait));
    };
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
    var openOtherYears = openingOtherYears();
    var following = DABBLE.followPage(list, links, function(index) { openOtherYears(document.getElementById(links[index].hash.slice(1))); });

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
      showOtherYears(link, link.getAttribute("aria-expanded") !== "true", function() {
        // Unless Write has opened in this page's place meanwhile (write_in_place.js).
        if (link.isConnected) { window.location = link.href; }
      });
    });

    // The years, where the list isn't.
    DABBLE.closingMenu(page.querySelector("details"));
  };
}());
