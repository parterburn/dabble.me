(function(){
  // The Journal (entries/index). Computers with room for it have a list of the days beside the
  // entries: it marks the one being read, and a click goes to another. Up and down do too, from
  // the list. Left and right go to the entry before and after, as on an entry's own page.
  window.DABBLE.pages.Entries_index = function(){
    var page = document.getElementById("journal");
    if (!page) { return; } // Photos
    var list = page.querySelector(".s-journal-days");
    var links = Array.from(list.querySelectorAll("a[href^='#entry-']"));
    var following = DABBLE.followPage(list, links);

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
