// The editor's own keys, on Write, Edit and the template editor: Enter and Escape, undo and redo, and
// the basic formats. The rest it comes with, for alignment, headings, indents and more, are the
// browser's again. Links have a row of their own (entry_editor/link.js), and Cmd+Enter saves
// (save_shortcut.js).
(function() {
  var KEPT = ["escape", "insertParagraph", "undo", "redo", "tab", "untab", "bold", "italic", "underline"];

  Object.values($.summernote.options.keyMap).forEach(function(keys) {
    Object.keys(keys).forEach(function(key) {
      if (KEPT.indexOf(keys[key]) === -1) { delete keys[key]; }
    });
  });
})();
