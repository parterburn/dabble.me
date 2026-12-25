(function(){
  window.DABBLE = window.DABBLE || {};

  // Photos (entries/photos): every year is on the page, most with empty squares for their photos.
  // Those come when the year is about to be on screen, from this same page with that year in the
  // address, and the squares hold their place, so nothing moves. The lists of years go to one.
  DABBLE.photoYears = function() {
    var page = document.getElementById("photos");
    var near = []; // the years to come that are on screen, or a screen away from it
    var asking = false;
    var timer;

    function ask() {
      if (asking || !near.length) { return; }
      asking = true;
      var year = near[0];
      $.get(year.querySelector(".j-photos-to-come").href).done(function(html) {
        var sent = new DOMParser().parseFromString(html, "text/html");
        page.querySelectorAll(".j-photos-to-come").forEach(function(squares) {
          var photos = sent.querySelector("#" + squares.parentElement.id + " > div.s-photo-grid");
          if (photos) { fill(squares, photos); }
        });
        // Signed out since, or its photos are gone. A tap on the squares still opens it.
        done(year);
        asking = false;
        ask();
      }).fail(function() {
        setTimeout(function() { asking = false; ask(); }, 10000); // offline, or too many requests
      });
    }

    function fill(squares, photos) {
      var focused = squares === document.activeElement;
      done(squares.parentElement);
      squares.replaceWith(photos);
      if (focused) { photos.querySelector("a").focus({ preventScroll: true }); }
      if ($(window).width() > 768) { UI.tooltips($(photos).find("[rel='tooltip']")); } // as in init.js
    }

    function done(year) {
      watching.unobserve(year);
      near = near.filter(function(other) { return other !== year; });
    }

    // Not the years that only fly by on the way to another.
    var watching = new IntersectionObserver(function(changes) {
      changes.forEach(function(change) {
        near = near.filter(function(year) { return year !== change.target; });
        if (change.isIntersecting) { near.push(change.target); }
      });
      clearTimeout(timer);
      timer = setTimeout(ask, 150);
    }, { rootMargin: "100% 0px" });
    page.querySelectorAll(".j-photos-to-come").forEach(function(squares) { watching.observe(squares.parentElement); });

    // Down the side on computers, which also marks the year being looked at.
    var side = document.querySelector(".s-side-nav");
    var links = side ? Array.from(side.querySelectorAll("a[href*='#photos-']")) : [];
    if (links.length) { DABBLE.followPage(side, links); }

    // In a menu everywhere else.
    var menu = page.querySelector("details");
    if (!menu) { return; }
    DABBLE.closingMenu(menu);
    menu.addEventListener("click", function(event) {
      var link = event.target.closest("a");
      if (!link || event.metaKey || event.ctrlKey || event.shiftKey || event.altKey) { return; }
      event.preventDefault();
      menu.open = false;
      var year = document.querySelector(link.hash);
      year.scrollIntoView();
      year.focus({ preventScroll: true });
    });
  };
}());
