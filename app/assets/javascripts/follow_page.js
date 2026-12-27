(function(){
  window.DABBLE = window.DABBLE || {};

  // Scrolls a column that does so on its own just enough to show a row of it, clear of anything that's
  // stuck at the top there.
  DABBLE.showRow = function(column, link) {
    var row = link.getBoundingClientRect();
    var box = column.getBoundingClientRect();
    var over = row.top - box.top - (parseFloat(getComputedStyle(column).scrollPaddingTop) || 0);
    if (over < 0) { column.scrollTop += over; }
    if (row.bottom > box.bottom) { column.scrollTop += row.bottom - box.bottom; }
  };

  // A list of links to parts of the page, in a column beside it that scrolls on its own: marks the
  // part being read, and a click goes to another. Without room for the column, it does nothing.
  // going(index) hears where a click, or go, is about to go. Gives back go(index), current() and shown().
  DABBLE.followPage = function(column, links, going) {
    var parts = links.map(function(link) { return document.getElementById(link.hash.slice(1)); });
    var wide = window.matchMedia("(min-width: 1100px)"); // $panes
    var top = parseFloat(getComputedStyle(document.documentElement).scrollPaddingTop);
    var current = -1;
    var asked = null; // the part gone to from the list, and how far down the page that is

    function mark(index) {
      if (index === current) { return; }
      if (links[current]) { links[current].removeAttribute("aria-current"); }
      links[current = index].setAttribute("aria-current", "true");
      DABBLE.showRow(column, links[index]);
    }

    // The last part to have got to the top of the window. At the end of the page that's the last
    // one, which may have no room to get there.
    function reading() {
      var end = document.documentElement.scrollHeight - window.innerHeight;
      if (end > 0 && window.scrollY >= end - 2) { return parts.length - 1; }
      return Math.max(0, parts.filter(function(part) { return part.getBoundingClientRect().top <= top + 40; }).length - 1);
    }

    function follow() {
      if (!wide.matches) { return; }
      // The last few can't get to the top, so the one that was asked for stays marked.
      if (asked && Math.abs(window.scrollY - asked.y) < 2) { return; }
      asked = null;
      mark(reading());
    }

    function go(index) {
      parts[index].scrollIntoView();
      asked = { index: index, y: window.scrollY };
      mark(index);
    }

    var waiting = false;
    window.addEventListener("scroll", function() {
      if (waiting) { return; }
      waiting = true;
      requestAnimationFrame(function() { waiting = false; follow(); });
    }, { passive: true });
    wide.addEventListener("change", follow);
    var linked = links.map(function(link) { return link.hash; }).indexOf(window.location.hash);
    if (linked >= 0 && wide.matches) { go(linked); } else { follow(); }

    function visit(index) {
      if (going) { going(index); }
      go(index);
    }

    // Photos above it are still loading, which moves it in Safari.
    document.addEventListener("load", function(event) {
      if (!asked || !(event.target instanceof Element)) { return; }
      if (parts[asked.index].compareDocumentPosition(event.target) & Node.DOCUMENT_POSITION_PRECEDING) { go(asked.index); }
    }, true);

    column.addEventListener("click", function(event) {
      var index = links.indexOf(event.target.closest("a"));
      if (index < 0 || event.metaKey || event.ctrlKey || event.shiftKey || event.altKey) { return; }
      event.preventDefault();
      visit(index);
      // A mouse stays in the list. Enter goes on to the part it went to.
      (event.detail ? links[index] : parts[index]).focus({ preventScroll: true });
    });

    return {
      go: visit,
      current: function() { return current; },
      shown: function() { return wide.matches; }
    };
  };
}());
