// The link row on Write and Edit: links the words that are selected, or adds the address itself, and
// changes or removes the link the cursor is in. close() puts the row away.
(function() {
  window.DABBLE = window.DABBLE || {};

  // Adds https:// where it's left off, and turns a space or a quote into its code (%20), so nothing
  // typed can end the address early. Codes already in it stay as they are.
  function toAddress(typed) {
    if (!/^(https?:\/\/|mailto:|tel:)/i.test(typed)) {
      typed = (/^[^\s\/@]+@[^\s\/@]+$/.test(typed) ? "mailto:" : "https://") + typed;
    }
    return encodeURI(typed).replace(/%25/g, "%");
  }

  DABBLE.entryLink = function(words, close) {
    var address = document.getElementById("entry-link-address");
    var add = document.getElementById("entry-link-add");
    var remove = document.getElementById("entry-link-remove");
    var at = null;   // the words to link
    var link = null; // or the link to change

    var linkAt = function(range) {
      var around = range.commonAncestorContainer;
      var found = (around.nodeType === Node.ELEMENT_NODE ? around : around.parentElement).closest("a");
      return found && words.node.contains(found) ? found : null;
    };

    var save = function() {
      var typed = address.value.trim();
      if (!typed) { return address.focus(); }

      var url = toAddress(typed);
      close();
      words.edit(function() {
        if (link) { return link.setAttribute("href", url); }

        words.focus(at);
        if (at.collapsed) {
          link = document.createElement("a");
          link.textContent = typed;
          link.href = url;
          at.insertNode(link);
          if (link.nextSibling && link.nextSibling.nodeName === "BR") { link.nextSibling.remove(); } // an empty line's
          at.setStartAfter(link);
          words.focus(at);
        } else {
          document.execCommand("createLink", false, url);
        }
        words.node.querySelectorAll("a:not([target])").forEach(function(link) { link.target = "_blank"; });
      });
      words.focus();
    };

    add.addEventListener("click", save);
    address.addEventListener("keydown", function(event) {
      if (event.key !== "Enter" || event.isComposing || event.keyCode === 229) { return; }
      if ((event.metaKey || event.ctrlKey) && !address.value.trim()) { return; } // saves the entry (save_shortcut.js)
      event.preventDefault(); // or it would save the entry
      save();
    });
    remove.addEventListener("click", function() {
      close();
      words.edit(function() { link.replaceWith.apply(link, link.childNodes); });
    });

    return {
      open: function() {
        at = words.cursor();
        link = linkAt(at);
        // The selection moves to the address, so the words to link are marked where that's supported.
        if (window.Highlight && CSS.highlights && !at.collapsed) { CSS.highlights.set("entry-link", new Highlight(at)); }
        address.value = link ? link.getAttribute("href") : "";
        add.textContent = link ? "Update" : "Add";
        remove.hidden = !link;
        address.focus();
        address.select();
      },
      close: function() { if (window.Highlight && CSS.highlights) { CSS.highlights.delete("entry-link"); } },
      here: function() { return Boolean(linkAt(words.cursor())); }
    };
  };
})();
