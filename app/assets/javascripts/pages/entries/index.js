(function(){
  // The Journal (entries/index). Computers with room for it have a list of the days beside the
  // entries: it marks the one being read, and a click goes to another. Up and down do too, from
  // the list. Left and right go to the entry before and after, as on an entry's own page.
  window.DABBLE.pages.Entries_index = function(){
    var page = document.getElementById("journal");
    if (!page) { return; } // Photos
    var list = page.querySelector(".s-journal-days");
    var links = Array.from(list.querySelectorAll("a[href^='#entry-']"));
    var entries = links.map(function(link) { return document.getElementById(link.hash.slice(1)); });
    var hasList = window.matchMedia("(min-width: 1100px)");
    var top = parseFloat(getComputedStyle(document.documentElement).scrollPaddingTop);
    var current = -1;
    var asked = null; // the entry gone to from the list, and how far down the page that is

    function mark(index) {
      if (index === current) { return; }
      if (links[current]) { links[current].removeAttribute("aria-current"); }
      links[current = index].setAttribute("aria-current", "true");

      // Keeps it in view in the list, clear of the month that's stuck at the top there.
      var row = links[index].getBoundingClientRect();
      var box = list.getBoundingClientRect();
      var over = row.top - box.top - parseFloat(getComputedStyle(list).scrollPaddingTop);
      if (over < 0) { list.scrollTop += over; }
      if (row.bottom > box.bottom) { list.scrollTop += row.bottom - box.bottom; }
    }

    // The entry whose date is at the top of the window.
    function reading() {
      return Math.max(0, entries.filter(function(entry) { return entry.getBoundingClientRect().top <= top + 40; }).length - 1);
    }

    function follow() {
      if (!hasList.matches) { return; }
      // The last few can't get to the top, so the one that was asked for stays marked.
      if (asked && Math.abs(window.scrollY - asked.y) < 2) { return; }
      asked = null;
      mark(reading());
    }

    function go(index) {
      entries[index].scrollIntoView();
      asked = { index: index, y: window.scrollY };
      mark(index);
    }

    var waiting = false;
    window.addEventListener("scroll", function() {
      if (waiting) { return; }
      waiting = true;
      requestAnimationFrame(function() { waiting = false; follow(); });
    }, { passive: true });
    hasList.addEventListener("change", follow);
    follow();

    // Photos above it are still loading, which moves it in Safari.
    page.addEventListener("load", function() { if (asked) { go(asked.index); } }, true);

    list.addEventListener("click", function(event) {
      var index = links.indexOf(event.target.closest("a"));
      if (index < 0 || event.metaKey || event.ctrlKey || event.shiftKey || event.altKey) { return; }
      event.preventDefault();
      go(index);
      // A mouse stays in the list, for the up and down keys. Enter goes on to the entry.
      (event.detail ? links[index] : entries[index]).focus({ preventScroll: true });
    });

    document.addEventListener("keydown", function(event) {
      if (!hasList.matches) { return; }
      var key = DABBLE.arrowKey(event);
      var from = links.indexOf(document.activeElement);
      var step;
      if (key === "ArrowUp" || key === "ArrowDown") {
        if (from < 0) { return; } // the page scrolls
        step = key === "ArrowUp" ? -1 : 1;
      } else if (key === "ArrowLeft" || key === "ArrowRight") {
        // Left is the day before, wherever that is.
        step = (key === "ArrowLeft") === (list.dataset.order === "newest") ? 1 : -1;
        from = current;
      } else { return; }

      if (!links[from + step]) { return; }
      event.preventDefault();
      go(from + step);
      if (list.contains(document.activeElement)) { links[from + step].focus({ preventScroll: true }); }
    });

    // On This Day under an entry, from the entry's own page.
    page.addEventListener("click", function(event) {
      var link = event.target.closest(".j-on-this-day > a");
      if (!link || event.metaKey || event.ctrlKey || event.shiftKey || event.altKey) { return; }
      event.preventDefault();
      var years = document.getElementById(link.getAttribute("aria-controls"));
      var open = link.getAttribute("aria-expanded") !== "true";
      link.setAttribute("aria-expanded", open);
      years.hidden = !open;
      if (!open || years.hasChildNodes()) { return; }

      $.get(link.href).done(function(html) {
        var section = new DOMParser().parseFromString(html, "text/html").querySelector("[aria-labelledby='other-years']");
        if (!section) { window.location = link.href; return; } // signed out since, or changed
        section.querySelector("#other-years").remove();
        // Some of these entries are on this page too, under the same ids.
        section.querySelectorAll("[id], [aria-controls]").forEach(function(element) {
          ["id", "aria-controls"].forEach(function(name) {
            if (element.hasAttribute(name)) { element.setAttribute(name, years.id + "-" + element.getAttribute(name)); }
          });
        });
        // Delete comes back here, not to the page this is from.
        section.querySelectorAll("a[data-method='delete']").forEach(function(link) {
          var url = new URL(link.href);
          url.searchParams.set("return_to", window.location.pathname + window.location.search);
          link.href = url;
        });
        years.replaceChildren.apply(years, Array.from(section.childNodes));
      }).fail(function() { window.location = link.href; });
    });

    // The years, where the list isn't: closed by Escape, or a click somewhere else.
    var years = page.querySelector("details");
    document.addEventListener("click", function(event) {
      if (!years.contains(event.target)) { years.open = false; }
    });
    years.addEventListener("keydown", function(event) {
      if (event.key !== "Escape" || !years.open) { return; }
      years.open = false;
      years.querySelector("summary").focus();
    });
  };
}());
