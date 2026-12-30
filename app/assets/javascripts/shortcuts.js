// Keyboard shortcuts: the ones between pages, the list of them all, and the ones shown with their
// buttons. data-keys has a button's as "Mod+B", where Mod is Cmd on a Mac and Ctrl everywhere else. A new
// shortcut goes in the list too (shared/_shortcuts).
(function() {
  window.DABBLE = window.DABBLE || {};

  var MAC = /Mac|iPhone|iPad/.test(navigator.platform);

  function isMod(event) {
    return MAC ? event.metaKey && !event.ctrlKey : event.ctrlKey && !event.metaKey;
  }

  DABBLE.shortcuts = {
    // As people know them: ⌘B on a Mac, Ctrl+B elsewhere.
    label: function(keys) {
      return MAC ? keys.replace("Mod+Alt+", "⌥⌘").replace("Mod+", "⌘").replace("Enter", "↩") : keys.replace("Mod", "Ctrl");
    },

    // Shows each button's name and keys when the mouse is over it, or it's reached with Tab. Not on a
    // touch screen, where a tap would leave them there.
    hints: function(selector) {
      document.querySelectorAll(selector).forEach(function(button) {
        var keys = button.dataset.keys;
        if (keys) { button.setAttribute("aria-keyshortcuts", keys.replace("Mod", MAC ? "Meta" : "Control")); }
      });
      if (!window.matchMedia("(hover: hover)").matches) { return; }

      UI.tooltips(selector);
      // Pressed, a button can change, close or leave the page without hearing that the mouse has gone.
      $(selector).on("click", function() { $(this).trigger("mouseleave"); });
    },

    // Whether it's Cmd+Option and a number, or Ctrl+Alt. By where the key is, as Option changes what it
    // types. On some keyboards Ctrl+Alt is AltGr, for typing the key's other character.
    isModAlt: function(event, number) {
      return event.code === "Digit" + number && event.altKey && !event.shiftKey && !event.getModifierState("AltGraph") &&
        isMod(event);
    },

    // From any page with the site's navigation: "n" for a new entry, "/" for Search, and "g" then a
    // letter for a tab or a page under Journal (data-shortcut in shared/_navbar). "?" shows the whole
    // list (shared/_shortcuts), and so does Cmd+/, also while writing, where "?" is typed.
    listen: function() {
      var started = null; // when "g" was pressed

      document.addEventListener("keydown", function(event) {
        if (/^(Shift|CapsLock)$/.test(event.key)) { return; }
        var key = (DABBLE.pageKey(event) || "").toLowerCase();
        var going = started !== null && event.timeStamp - started < 1500;
        started = null;
        if (event.repeat || document.querySelector("dialog[open]")) { return; }
        if (key === "?" || (event.key === "/" && !event.altKey && isMod(event))) {
          event.preventDefault();
          return DABBLE.shortcuts.show();
        }
        if (!key) { return; }
        if (key === "g") { return started = event.timeStamp; }

        var link = document.querySelector('.site-header [data-shortcut="' + CSS.escape((going ? "g " : "") + key) + '"]');
        if (!link) { return; }

        event.preventDefault(); // or it would be typed in the page that opens
        var field = location.pathname === link.pathname && document.querySelector("main .s-search-field");
        if (key === "/" && field) { return field.select(); } // on Search already
        link.click();
      });

      // Esc leaves a search box with nothing in it, so the keys above work again. With words in it, the
      // browser's own Esc clears them first.
      document.addEventListener("keydown", function(event) {
        if (event.key !== "Escape" || event.isComposing || !event.target.matches(".s-search-field")) { return; }
        if (!event.target.value) { event.target.blur(); }
      });
    },

    show: function() {
      var dialog = document.getElementById("shortcuts");
      if (!dialog) { return; }

      dialog.querySelectorAll("[data-keys]").forEach(function(keys) { keys.textContent = DABBLE.shortcuts.label(keys.dataset.keys); });
      dialog.onclick = function(event) { // on the X, or outside the box, which is the dialog itself
        if (event.target === dialog || event.target.closest(".close")) { dialog.close(); }
      };
      dialog.showModal();
    }
  };
})();
