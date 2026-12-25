// The entry itself on Write and Edit (entries/_editor): the formatted text, without a toolbar of its
// own. The page's `on` has:
//   changed()      after anything changes what's written
//   moved()        after that, and whenever the cursor moves
//   key(event)     a key pressed in the text, before it does anything
//   photos(files)  photos pasted into it
(function() {
  window.DABBLE = window.DABBLE || {};

  DABBLE.entryWords = function(textarea, on) {
    var $text = $(textarea);
    var cursor = null; // a Range, which the browser keeps in step with the text

    $text.summernote({
      toolbar: [],
      popover: { image: [], link: [], table: [], air: [] },
      placeholder: " ", // the page writes the question
      disableDragAndDrop: true,
      disableResizeEditor: true,
      callbacks: {
        onKeydown: function(event) { on.key(event); },
        onImageUpload: function(files) { on.photos(files); }
      }
    });

    var editor = $text.data("summernote");
    var node = editor.layoutInfo.editable[0];
    var selection = window.getSelection();
    node.setAttribute("role", "textbox");
    node.setAttribute("aria-multiline", "true");
    node.setAttribute("aria-label", "Entry");

    var here = function() {
      var inText = selection.rangeCount > 0 && node.contains(selection.anchorNode) && node.contains(selection.focusNode);
      if (inText) { cursor = selection.getRangeAt(0).cloneRange(); }
      return inText;
    };
    var remember = function() { if (here()) { on.moved(); } };
    document.addEventListener("selectionchange", remember);

    var words = {
      node: node,
      html: function() { return $text.summernote("code"); },
      set: function(html) { $text.summernote("code", html); },
      blank: function() { return !node.textContent.trim(); },
      // Where the writer last was: at the end, if they haven't been in the text.
      cursor: function() {
        here(); // selectionchange comes a moment after the change
        if (cursor && node.contains(cursor.startContainer) && (cursor.startContainer !== node || !cursor.collapsed)) { return cursor.cloneRange(); }

        var end = document.createRange();
        end.selectNodeContents(node);
        end.collapse(false);
        return end;
      },
      focus: function(range) {
        range = range || words.cursor();
        node.focus({ preventScroll: true });
        selection.removeAllRanges();
        selection.addRange(range);
        editor.modules.editor.setLastRange();
      },
      put: function(place, offset) {
        var range = document.createRange();
        range.setStart(place, offset);
        words.focus(range);
      },
      // Where the cursor is on the screen. An empty line has no letters to go by.
      caret: function() {
        var range = words.cursor();
        var line = range.startContainer.childNodes[range.startOffset] || range.startContainer;
        return range.getClientRects()[0] || (line.nodeType === Node.ELEMENT_NODE ? line : line.parentElement).getBoundingClientRect();
      },
      // Makes a change to the text that one undo takes back.
      edit: function(change) {
        editor.modules.editor.history.recordUndo();
        change();
        $text.summernote("afterCommand");
        remember();
      },
      format: function(command) {
        // Only when they've left the text: it would undo a format turned on for what's typed next.
        if (document.activeElement !== node) { words.focus(); }
        $text.summernote(command);
        remember();
      },
      // The paragraph, list item or loose line a place in the text is on, right under the text itself.
      lineAt: function(range) {
        var line = $.summernote.range.create(range.startContainer, range.startOffset, range.startContainer, range.startOffset).wrapBodyInlineWithPara().sc;
        if (line === node) { line = node.lastChild; }
        while (line.parentNode !== node) { line = line.parentNode; }
        return line;
      },
      ask: function(question) { node.parentElement.querySelector(".note-placeholder").textContent = question; }
    };

    $text.on("summernote.change", function() {
      on.changed();
      on.moved();
    });
    // An AI assistant fills in the field the form sends (toolparamdescription). As with the ones
    // that write through the connector, it's plain text: any HTML in it is just words.
    textarea.addEventListener("input", function() {
      if (textarea.value !== words.html()) { words.set(DABBLE.drafts.toHtml({ text: textarea.value })); }
    });

    return words;
  };
})();
