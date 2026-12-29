(function(){
  window.DABBLE = window.DABBLE || {};

  // Lists of entries on a phone: one longer than a few lines is cut (.s-journal-preview,
  // entries.scss) and gets "Show more".
  DABBLE.entryPreviews = function(){
    var LINES_LET_BE = 2; // no button for a line or two more
    var texts = document.querySelectorAll(".s-journal-preview");

    var button = function(text) { return text.nextElementSibling; };

    function show(text) {
      text.classList.add("is-open");
      text.classList.remove("is-cut");
      text.style.maxHeight = "";
      button(text).hidden = true;
    }

    // How far down the last line that shows in full goes.
    function lastLine(text) {
      var box = text.getBoundingClientRect();
      var range = document.createRange();
      range.selectNodeContents(text);
      return Array.from(range.getClientRects()).reduce(function(end, line) {
        return line.bottom <= box.bottom + 1 ? Math.max(end, line.bottom - box.top) : end;
      }, 0);
    }

    // A search found this entry for words further down, so it's not cut.
    function hidesMatch(text) {
      var match = text.querySelector("mark");
      return !!match && match.getBoundingClientRect().bottom > text.getBoundingClientRect().bottom;
    }

    function check(text) {
      if (text.classList.contains("is-open")) { return; }
      text.classList.remove("is-cut", "is-whole");
      text.style.maxHeight = "";
      var more = text.scrollHeight - text.clientHeight;
      var cut = more > parseFloat(getComputedStyle(text).lineHeight) * LINES_LET_BE && !hidesMatch(text);
      button(text).hidden = !cut;
      text.classList.toggle("is-whole", !cut);
      text.classList.toggle("is-cut", cut);
      if (cut) { text.style.maxHeight = Math.ceil(lastLine(text)) + "px"; }
    }

    texts.forEach(function(text) {
      check(text);
      // The browser scrolls the hidden part into view for Tab to a link in it, or Find on the page.
      text.addEventListener("scroll", function() {
        if (text.classList.contains("is-cut")) { text.scrollTop = 0; show(text); }
      });
      button(text).addEventListener("click", function() {
        show(text);
        text.focus({ preventScroll: true }); // the button is gone
      });
    });

    // A tap anywhere on an entry, as in the iOS app: a cut one shows the rest, any other opens its
    // page. Its links and buttons keep their own, but for the photo, which is on that page too.
    var phone = window.matchMedia("(max-width: 767px)");
    var closedMenu;
    window.addEventListener("pointerdown", function() {
      closedMenu = !!document.querySelector(".j-entry-menu [aria-expanded=true], [aria-controls='month-menu'][aria-expanded=true]"); // entry_menu.js, pages/entries/index.js
    }, true);
    // On each entry, as an iPhone sends no click to the document for a tap on plain text.
    document.querySelectorAll("[data-entry-page]").forEach(function(entry) {
      entry.addEventListener("click", function(event) {
        if (!phone.matches || event.metaKey || event.ctrlKey || event.shiftKey) { return; }
        if (event.target.closest("a:not(.j-photo), button, summary")) { return; }
        event.preventDefault();
        // That tap was to close the menu, or let go of selected words.
        if (closedMenu || String(getSelection())) { closedMenu = false; return; }
        var cut = entry.querySelector(".is-cut");
        if (cut) { show(cut); } else { DABBLE.openPage(entry.dataset.entryPage, entry); }
      });
    });

    // On turning the phone. (Its browser's bars coming and going change only the height.)
    var width = window.innerWidth;
    window.addEventListener("resize", function() {
      if (window.innerWidth === width) { return; }
      width = window.innerWidth;
      texts.forEach(check);
    });
  };

  // A photo that's still being saved shows up once it's done. (Not in the Journal: loading a long
  // list again loses the reader's place.)
  DABBLE.uploadingPhotos = function(){
    if (window.action === "Entries_index" || !document.querySelector(".j-photo[data-uploading]")) { return; }
    setTimeout(function() {
      // Unless Write is open in its place (write_in_place.js).
      if (document.querySelector(".j-photo[data-uploading]")) { window.location.reload(); }
    }, 4500);
  };
}());
