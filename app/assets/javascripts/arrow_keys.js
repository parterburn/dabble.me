(function(){
  window.DABBLE = window.DABBLE || {};

  // The key, when it's one a page can use: not one typed in a field, or part of a shortcut of the
  // browser's. "?" and "/" need Shift on some keyboards.
  DABBLE.pageKey = function(event) {
    if (event.defaultPrevented || event.altKey || event.ctrlKey || event.metaKey) { return null; }
    if (event.shiftKey && !/^[?\/]$/.test(event.key)) { return null; }
    if (event.target.closest("input, select, textarea, dialog, [contenteditable]") || document.querySelector("dialog[open]")) { return null; }
    return event.key;
  };

  // Which arrow key a page can use to go between entries.
  DABBLE.arrowKey = function(event) {
    return /^Arrow/.test(event.key) ? DABBLE.pageKey(event) : null;
  };
}());
