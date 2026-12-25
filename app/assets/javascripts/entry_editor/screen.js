// Fits Write and Edit (entry_editor.css) to what a phone's keyboard leaves in view, which the page
// itself doesn't hear about, and keeps the line being written in sight. `caret()` is where that is.
(function() {
  window.DABBLE = window.DABBLE || {};

  DABBLE.entryScreen = function(page, text, caret) {
    var view = window.visualViewport;
    var reveal = function() {
      if (!text.contains(document.activeElement)) { return; }

      var line = caret();
      var area = text.getBoundingClientRect();
      if (line.bottom > area.bottom - 16) { text.scrollTop += line.bottom - area.bottom + 32; }
      if (line.top < area.top + 8) { text.scrollTop -= area.top - line.top + 16; }
    };

    if (view) {
      var fit = function() {
        // Zoomed in, the page stays as it is and the reader moves around it.
        var keyboard = view.scale < 1.05 && window.innerHeight - view.height > 100;
        page.classList.toggle("has-keyboard", keyboard);
        page.style.setProperty("--view-height", keyboard ? view.height + "px" : "");
        page.style.setProperty("--view-top", keyboard ? view.offsetTop + "px" : "");
      };
      fit(); // the keyboard can be up already (write_in_place.js)
      view.addEventListener("resize", fit);
      view.addEventListener("scroll", fit);
    }
    new ResizeObserver(reveal).observe(text);
  };
})();
