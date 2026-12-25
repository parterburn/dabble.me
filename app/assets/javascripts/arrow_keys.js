(function(){
  window.DABBLE = window.DABBLE || {};

  // Which arrow key a page can use to go between entries: not one that moves the cursor in a field,
  // or with Alt or Cmd is the browser's Back.
  DABBLE.arrowKey = function(event) {
    if (!/^Arrow/.test(event.key) || event.defaultPrevented) { return null; }
    if (event.altKey || event.ctrlKey || event.metaKey || event.shiftKey) { return null; }
    if (event.target.closest("input, select, textarea, dialog, [contenteditable]") || document.querySelector("dialog[open]")) { return null; }
    return event.key;
  };
}());
