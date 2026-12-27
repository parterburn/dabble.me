// The writer's hashtags on Write and Edit, as in the iPhone app: a row of them to tag the entry with,
// and the ones that start like the tag being typed.
(function() {
  window.DABBLE = window.DABBLE || {};

  var WORD = "[\\p{L}\\p{N}_]";

  function chip(tag, picked) {
    var button = document.createElement("button");
    button.type = "button";
    button.textContent = "#" + tag;
    button.addEventListener("click", function() { picked(tag); });
    return button;
  }

  // "#Leo, #Maya and #Silas"
  function named(tags) {
    return new Intl.ListFormat("en").format(tags.map(function(tag) { return "#" + tag; }));
  }

  function same(one, other) { return one.toLowerCase() === other.toLowerCase(); }

  // Where a tag's word is first written in the entry without a "#" in front of it, outside links.
  function findWord(node, tag) {
    var pattern = new RegExp("(^|[^#\\p{L}\\p{N}_])" + tag + "(?!" + WORD + ")", "iu");
    var texts = document.createTreeWalker(node, NodeFilter.SHOW_TEXT);
    while (texts.nextNode()) {
      var match = texts.currentNode.data.match(pattern);
      if (match && !texts.currentNode.parentElement.closest("a")) {
        return { text: texts.currentNode, at: match.index + match[1].length };
      }
    }
    return null;
  }

  DABBLE.entryTags = function(words, url) {
    var row = document.getElementById("entry-tags");
    var find = document.getElementById("entry-tag-find");
    var list = document.getElementById("entry-tag-list");
    var note = document.getElementById("entry-tag-note");
    var matches = document.getElementById("entry-tag-matches");
    var typing = document.getElementById("entry-typing");
    var tags = [];
    var written = []; // the ones offered that are words in the entry
    var loading = null;

    // Asked for once, the first time there's a use for them.
    var load = function() {
      loading = loading || fetch(url, { headers: { Accept: "application/json" } }).then(function(response) {
        if (!response.ok) { throw new Error("tags"); }
        return response.json();
      }).then(function(answer) { tags = answer.tags; }).catch(function(error) {
        loading = null;
        throw error;
      });
      return loading;
    };

    var say = function(text, unseen) {
      note.textContent = text;
      note.classList.toggle("sr-only", Boolean(unseen));
    };

    // The tags that are words in the entry already, then the rest, last used first.
    var show = function() {
      var used = (words.node.innerText.match(/#[\p{L}\p{N}_]+/gu) || []).map(function(tag) { return tag.slice(1).toLowerCase(); });
      var typed = find.value.trim().replace(/^#/, "").toLowerCase();
      var offered = tags.filter(function(tag) {
        return used.indexOf(tag.toLowerCase()) === -1 && tag.toLowerCase().indexOf(typed) !== -1;
      });
      written = offered.filter(function(tag) { return findWord(words.node, tag); });
      var rest = offered.filter(function(tag) { return written.indexOf(tag) === -1; });
      list.replaceChildren.apply(list, written.concat(rest).slice(0, 40).map(function(tag, index) {
        var button = chip(tag, add);
        button.classList.toggle("is-matching", index < written.length);
        return button;
      }));
      matches.hidden = !written.length;
      matches.setAttribute("aria-label", written.length > 3 ? "Add " + written.length + " matching tags" : "Add " + named(written));
    };

    var add = function(tag) {
      var chips = Array.from(list.children);
      var place = chips.indexOf(document.activeElement);
      var writing = document.activeElement === words.node;
      words.edit(function() {
        var word = findWord(words.node, tag);
        if (word) { return word.text.insertData(word.at, "#"); }

        var end = document.createRange();
        end.selectNodeContents(words.node);
        end.collapse(false);
        var line = words.lineAt(end);
        while (/^(UL|OL|LI|DIV|BLOCKQUOTE)$/.test(line.tagName) && line.lastElementChild && /^(UL|OL|LI|DIV|P|BLOCKQUOTE)$/.test(line.lastElementChild.tagName)) {
          line = line.lastElementChild;
        }
        while (line.lastChild && line.lastChild.nodeName === "BR") { line.lastChild.remove(); }
        var text = document.createTextNode((/\S$/.test(line.textContent) ? " #" : "#") + tag);
        line.append(text);
        if (writing) { words.put(text, text.length); }
        text.parentElement.scrollIntoView({ block: "nearest" });
      });
      show();
      say("Added #" + tag + ".", true);
      if (place !== -1) { (list.children[Math.min(place, list.children.length - 1)] || find).focus(); }
    };

    // The sparkles: every tag that's a word in the entry, in one step for undo.
    var addMatches = function() {
      var added = written;
      var here = document.activeElement === matches;
      words.edit(function() {
        added.forEach(function(tag) {
          var word = findWord(words.node, tag);
          if (word) { word.text.insertData(word.at, "#"); }
        });
      });
      show();
      say("Added " + named(added) + ".", true);
      if (here) { (find.offsetParent ? find : words).focus(); }
    };

    matches.addEventListener("click", addMatches);
    DABBLE.shortcuts.hints("#entry-tag-matches");
    find.addEventListener("input", show);
    find.addEventListener("keydown", function(event) {
      if (event.key !== "Enter" || event.isComposing || event.keyCode === 229) { return; }
      if ((event.metaKey || event.ctrlKey) && !find.value.trim()) { return; } // saves the entry (save_shortcut.js)
      event.preventDefault(); // or it would save the entry
      var typed = find.value.trim().replace(/^#/, "").replace(/\s+/g, "");
      if (!typed) { return; }
      if (!/^\d*[a-z_]\w*$/i.test(typed)) { return say("Tags are letters and numbers, with no spaces."); }

      find.value = "";
      add(tags.find(function(tag) { return same(tag, typed); }) || typed);
    });

    // What's typed after the "#" the cursor is in, where that starts and where the word ends.
    var typedAt = function() {
      var cursor = words.cursor();
      var text = cursor.startContainer;
      if (document.activeElement !== words.node || !cursor.collapsed || text.nodeType !== Node.TEXT_NODE) { return null; }

      var before = text.data.slice(0, cursor.startOffset).match(/(?:^|[^#\p{L}\p{N}_])#([\p{L}_][\p{L}\p{N}_]*)$/u);
      if (!before) { return null; }

      var rest = text.data.slice(cursor.startOffset).match(/^[\p{L}\p{N}_]*/u)[0];
      return { text: text, typed: before[1], start: cursor.startOffset - before[1].length, end: cursor.startOffset + rest.length };
    };

    // Keeps the letters as they were typed: "l" and Leo give "leo".
    var finish = function(tag) {
      var at = typedAt();
      if (!at) { return; }

      var range = document.createRange();
      range.setStart(at.text, at.start);
      range.setEnd(at.text, at.end);
      words.focus(range);
      document.execCommand("insertText", false, at.typed + tag.slice(at.typed.length) + (/^\s/.test(at.text.data.slice(at.end)) ? "" : " "));
    };

    // On a computer, right under the tag being typed. On a phone, the row over the tools (entry_editor.css).
    var place = function() {
      if (typing.hidden || getComputedStyle(typing).position !== "absolute") { return; }

      var area = typing.offsetParent.getBoundingClientRect();
      var caret = words.caret();
      var below = caret.bottom - area.top + 6;
      typing.style.left = Math.max(24, Math.min(caret.left - area.left - 24, area.width - typing.offsetWidth - 24)) + "px";
      typing.style.top = (below + typing.offsetHeight > area.height ? caret.top - area.top - typing.offsetHeight - 6 : below) + "px";
    };

    var offer = function() {
      var at = typedAt();
      if (at && !tags.length && !loading) { load().then(offer, function() {}); }
      var found = !at ? [] : tags.filter(function(tag) {
        return tag.length > at.typed.length && same(tag.slice(0, at.typed.length), at.typed);
      });
      typing.hidden = !found.length;
      typing.replaceChildren.apply(typing, found.slice(0, matchMedia("(min-width: 768px)").matches ? 4 : 20).map(function(tag, index) {
        var button = chip(tag, finish);
        if (index === 0) {
          var hint = document.createElement("kbd");
          hint.textContent = "Tab";
          hint.setAttribute("aria-hidden", "true");
          button.append(hint);
        }
        return button;
      }));
      place();
    };

    document.getElementById("entry-text").addEventListener("scroll", place, { passive: true });
    window.addEventListener("resize", place);
    words.node.addEventListener("blur", function() { typing.hidden = true; });

    return {
      open: function() {
        find.value = "";
        if (matchMedia("(pointer: fine)").matches) { find.focus(); }
        if (!tags.length) { say("Finding your tags…"); }
        load().then(function() {
          say(tags.length ? "" : "Tags you use will be here. Type # and a word in your entry to add one.");
          show();
        }, function() { say("Your tags couldn't be loaded. Try again in a moment."); });
      },
      close: function() {},
      // The sparkles' shortcut, which works with the row closed too. Gives whether there were any to add.
      addMatches: function() {
        return load().then(function() {
          if (row.hidden) { find.value = ""; }
          show();
          if (!written.length) { return false; }
          addMatches();
          return true;
        }, function() { return false; });
      },
      refresh: function() { if (!row.hidden) { show(); } },
      offer: offer,
      // Whether there were any to put away.
      closeOffer: function() {
        var offered = !typing.hidden;
        typing.hidden = true;
        return offered;
      },
      // Tab takes the first one. Enter always starts a new line.
      key: function(event) {
        if (event.key !== "Tab" || event.shiftKey || typing.hidden) { return; }

        event.preventDefault();
        typing.firstElementChild.click();
      }
    };
  };
})();
