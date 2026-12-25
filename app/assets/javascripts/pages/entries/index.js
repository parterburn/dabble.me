(function(){
  // The Journal on a phone: an entry longer than a few lines is cut (.s-journal-text, entries.scss)
  // and gets "Show more".
  window.DABBLE.pages.Entries_index = function(){
    var LINES_LET_BE = 2; // no button for a line or two more

    function show(text) {
      text.classList.add("is-open");
      text.classList.remove("is-cut");
      text.nextElementSibling.hidden = true;
    }

    function check(text) {
      if (text.classList.contains("is-open")) { return; }
      var more = text.scrollHeight - text.clientHeight;
      var line = parseFloat(getComputedStyle(text).lineHeight);
      if (more > 0 && more <= line * LINES_LET_BE) { show(text); return; }
      text.classList.toggle("is-cut", more > 0);
      text.nextElementSibling.hidden = more <= 0;
    }

    var texts = document.querySelectorAll(".s-journal-text");
    // Checked again when the width changes, as on turning the phone.
    var resized = new ResizeObserver(function(changes) {
      changes.forEach(function(change) { check(change.target); });
    });
    texts.forEach(function(text) {
      resized.observe(text);
      // The browser scrolls the hidden part into view for Tab to a link in it, or Find on the page.
      text.addEventListener("scroll", function() { text.scrollTop = 0; show(text); });
      text.addEventListener("click", function(event) {
        if (!text.classList.contains("is-cut") || event.target.closest("a") || String(getSelection())) { return; }
        show(text);
      });
      text.nextElementSibling.addEventListener("click", function() {
        show(text);
        text.focus({ preventScroll: true }); // the button is gone
      });
    });
  };
}());
