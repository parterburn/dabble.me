// Keyboard shortcuts shown with their buttons. A button's data-keys has them as "Mod+B", where Mod is
// Cmd on a Mac and Ctrl everywhere else.
(function() {
  window.DABBLE = window.DABBLE || {};

  var MAC = /Mac|iPhone|iPad/.test(navigator.platform);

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
        (MAC ? event.metaKey && !event.ctrlKey : event.ctrlKey && !event.metaKey);
    },

    // "c" opens Write from the pages whose Write button says so (shared/_navbar).
    write: function() {
      document.addEventListener("keydown", function(event) {
        if (event.repeat || (DABBLE.pageKey(event) || "").toLowerCase() !== "c") { return; }
        var link = document.querySelector(".site-header__write[data-keys]"); // not there once Write has opened in place
        if (!link) { return; }

        event.preventDefault(); // or an iPad would type it in the entry
        link.click();
      });
    }
  };
})();
