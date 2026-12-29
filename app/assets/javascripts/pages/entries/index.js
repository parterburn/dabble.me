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

  // The years and months, where the list of days isn't: a month's name opens them right under it, or
  // over it when there's more room there. Escape, a click elsewhere, or tabbing away closes them.
  function monthMenu(page) {
    var menu = document.getElementById("month-menu");
    var opener;

    function close() {
      if (!opener) { return; }
      opener.setAttribute("aria-expanded", "false");
      menu.hidden = true;
      opener = null;
    }

    function open(button) {
      close();
      opener = button;
      button.setAttribute("aria-expanded", "true");
      button.after(menu);
      menu.hidden = false;

      var band = button.parentElement.getBoundingClientRect();
      var tabs = document.querySelector(".site-nav").getBoundingClientRect();
      var tabsBelow = tabs.top > window.innerHeight / 2; // on phones
      var above = band.top - (tabsBelow ? 0 : Math.max(tabs.bottom, 0)) - band.height; // clear of the month stuck there
      var below = (tabsBelow ? tabs.top : window.innerHeight) - band.bottom;
      var up = below < Math.min(menu.scrollHeight, 300) && above > below;
      menu.toggleAttribute("data-up", up);
      // Ending halfway down a row says there's more.
      var room = Math.min((up ? above : below) - 12, window.innerHeight * 0.6);
      var row = menu.querySelector("a").offsetHeight + 2;
      menu.style.maxHeight = (menu.scrollHeight + 2 > room ? (Math.floor((room - 7) / row - 0.5) + 0.5) * row + 7 : room) + "px";

      var chosen = menu.querySelector("[aria-current]");
      menu.scrollTop = 0;
      if (chosen) { menu.scrollTop = chosen.getBoundingClientRect().top - menu.getBoundingClientRect().top - (menu.clientHeight - chosen.offsetHeight) / 2; }
    }

    page.addEventListener("click", function(event) {
      var button = event.target.closest("[aria-controls='month-menu']");
      if (button) { return button === opener ? close() : open(button); }
      if (menu.contains(event.target) && event.target.closest("a")) { close(); } // for Back
    });
    // (A tap on plain text sends no click to the document on an iPhone.)
    ["pointerdown", "focusin"].forEach(function(name) {
      document.addEventListener(name, function(event) {
        if (opener && !opener.parentElement.contains(event.target)) { close(); }
      });
    });
    document.addEventListener("keydown", function(event) {
      if (event.key !== "Escape" || !opener) { return; }
      opener.focus();
      close();
    });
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

    monthMenu(page);
  };
}());
