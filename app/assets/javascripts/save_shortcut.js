// Cmd+Enter, or Ctrl+Enter, presses a form's Save button, wherever the cursor is on the page. A field
// with a use of its own for Enter keeps it, and so does a link, which opens in a new tab.
(function() {
  window.DABBLE = window.DABBLE || {};

  DABBLE.saveShortcut = function(form) {
    DABBLE.shortcuts.hints("#" + form.id + " [type=submit]");
    document.addEventListener("keydown", function(event) {
      if (event.key !== "Enter" || !(event.metaKey || event.ctrlKey) || event.shiftKey || event.altKey) { return; }
      if (event.defaultPrevented || !form.isConnected || document.querySelector("dialog[open]") || event.target.closest("a[href]")) { return; }

      event.preventDefault();
      if (!event.repeat) { form.querySelector("[type=submit]").click(); }
    });
  };
})();
