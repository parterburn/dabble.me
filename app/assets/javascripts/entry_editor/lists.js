// Turns a line into a list as it's typed on Write and Edit: "- ", "* " or "• " at its start gives
// bullets, and "1. " gives numbers. Undo, or Backspace right after, gives back what was typed.
(function() {
  window.DABBLE = window.DABBLE || {};

  // The list right before or after a line, past any blank text between their tags.
  function listBeside(line, side, kind) {
    var beside = line[side];
    while (beside && beside.nodeType === Node.TEXT_NODE && !beside.data.trim()) { beside = beside[side]; }
    return beside && beside.nodeName === kind ? beside : null;
  }

  DABBLE.entryLists = function(words) {
    var made = null; // where the cursor goes in a list that was just made

    // From the start of the line to the cursor, when that's a marker and a space. A list has its own
    // lines already, and a quote or a heading stays one.
    var typedMarker = function() {
      var cursor = words.cursor();
      var text = cursor.startContainer;
      if (!cursor.collapsed || text.nodeType !== Node.TEXT_NODE) { return null; }

      // An emailed or pasted one can have paragraphs inside it.
      if (text.parentElement.closest("li, blockquote, pre, h1, h2, h3, h4, h5, h6, td, th")) { return null; }
      var line = text.parentElement.closest("p, div");
      if (line !== words.node && line.querySelector("p, div, ul, ol, blockquote")) { return null; }

      cursor.setStart(line, 0);
      return /^([-*•]|\d+\.)[ \u00a0]$/.test(cursor.toString()) && !cursor.cloneContents().querySelector("br") ? cursor : null;
    };

    var convert = function() {
      var typed = typedMarker();
      if (!typed) { return; }

      // Words that aren't in a paragraph yet, on the first line, get one here.
      if (typed.startContainer === words.node) {
        var text = typed.endContainer;
        var end = typed.endOffset;
        words.lineAt(typed);
        words.put(text, end);
        typed = typedMarker();
        if (!typed) { return; }
      }
      var line = typed.startContainer;
      var number = parseInt(typed.toString(), 10); // not a number for a bullet
      var kind = isNaN(number) ? "UL" : "OL";
      var list = listBeside(line, "previousSibling", kind);
      if (kind === "OL" && list && number !== list.children.length + 1) { list = null; }
      // Lists count from 1 once they're saved, so any other number only goes on from the list right above.
      if (kind === "OL" && number !== 1 && !list) { return; }

      words.edit(function() {
        typed.deleteContents();
        var item = document.createElement("li");
        item.append.apply(item, line.childNodes);
        item.normalize();
        // Bold turned on for the line stays on.
        var start = item;
        while (start.firstChild && /^(B|STRONG|I|EM|U)$/.test(start.firstChild.nodeName)) { start = start.firstChild; }
        if (!item.textContent) { start.innerHTML = "<br>"; }

        var next = listBeside(line, "nextSibling", kind);
        if (list) {
          list.append(item);
          line.remove();
        } else {
          list = document.createElement(kind);
          list.append(item);
          line.replaceWith(list);
        }
        if (next) {
          list.append.apply(list, next.childNodes);
          next.remove();
        }
        words.put(start, 0);
        made = start;
      });
    };

    words.node.addEventListener("beforeinput", function(event) {
      var cursor = words.cursor();
      var justMade = made && cursor.collapsed && cursor.startContainer === made && cursor.startOffset === 0;
      made = null;
      if (!justMade || event.inputType !== "deleteContentBackward" || !event.cancelable) { return; }
      event.preventDefault();
      var list = words.html();
      words.format("undo");
      if (words.html() === list) { words.format("undo"); } // a computer's keyboard notes the key press as a step
    });
    // Some phone keyboards hold a line back until the word is done.
    words.node.addEventListener("input", function(event) {
      if (event.inputType === "insertText" && !event.isComposing) { convert(); }
    });
    words.node.addEventListener("compositionend", convert);
  };
})();
