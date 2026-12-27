// Write and Edit (entries/_editor). The text, the link and tag rows, and the fit to the screen are in
// entry_editor/.
(function(){
  function toDate(day) { return new Date(day + "T12:00:00"); }

  function complain(text) {
    var problem = document.getElementById("entry-problem");
    problem.hidden = false;
    problem.textContent = text;
    document.getElementById("entry-text").scrollTop = 0;
  }


  // Puts a prompt in the entry in bold, on a line of its own where the writer is, with the cursor
  // under it for the answer, as in the iPhone app.
  function insertPrompt(words, question) {
    words.edit(function() {
      var line = words.lineAt(words.cursor());
      var answer = $("<p><br></p>")[0];
      line.after($("<p>").append($("<b>").text(question))[0], answer);
      if (/^(<br>|&nbsp;|\s)*$/.test(line.innerHTML)) { line.remove(); }
      words.put(answer, 0);
    });
  }

  // Formats, and the rows some buttons open, one at a time. Returns a function that opens a row by
  // name, or closes the one that's open.
  function toolbar(words, rows) {
    var tools = document.getElementById("entry-tools");
    var formats = Array.from(tools.querySelectorAll("[data-command]"));
    DABBLE.shortcuts.hints("#entry-tools button");
    var openers = Array.from(tools.querySelectorAll("[data-row]:not(#entry-bulb)"));
    var open = null;

    var show = function(name) {
      // Closed with the cursor in it, a row hands it back to the text.
      var inRow = document.activeElement.closest("#entry-link, #entry-tags");
      if (open) { rows[open].close(); }
      open = name;
      openers.forEach(function(button) {
        var chosen = button.dataset.row === name;
        button.setAttribute("aria-expanded", String(chosen));
        document.getElementById(button.getAttribute("aria-controls")).hidden = !chosen;
      });
      if (inRow) { words.focus(); }
      if (name) { rows[name].open(); }
      rows.changed();
    };

    formats.forEach(function(button) {
      button.addEventListener("click", function() { words.format(button.dataset.command); });
    });
    openers.forEach(function(button) {
      button.addEventListener("click", function() { show(open === button.dataset.row ? null : button.dataset.row); });
    });
    // A tap on a button leaves the cursor in the text, and a phone's keyboard up.
    document.querySelectorAll("#entry-tools, #entry-rows, #entry-typing, #entry-template").forEach(function(area) {
      area.addEventListener("mousedown", function(event) {
        if (!event.target.closest("input, select, label")) { event.preventDefault(); }
      });
    });

    // The formats' own row, on a phone. It stays until it's put away here, with the link row it opened.
    var format = document.getElementById("entry-format");
    format.addEventListener("click", function() {
      var formatting = tools.classList.toggle("is-formatting");
      format.setAttribute("aria-expanded", String(formatting));
      if (!formatting && open === "link") { show(null); }
    });

    // One Tab stop, with the arrow keys between the buttons: what focusgroup does where it's supported.
    if (!("focusGroup" in HTMLElement.prototype)) {
      var all = Array.from(tools.querySelectorAll("button"));
      var shown = function() { return all.filter(function(button) { return button.offsetParent; }); };
      var reach = function(chosen) { all.forEach(function(button) { button.tabIndex = button === chosen ? 0 : -1; }); };
      reach(shown()[0]);
      // Which ones there are changes with the width, and with Format.
      new ResizeObserver(function() {
        var stop = all.find(function(button) { return button.tabIndex === 0; });
        if (!stop || !stop.offsetParent) { reach(shown()[0]); }
      }).observe(tools);
      tools.addEventListener("focusin", function(event) { reach(event.target); });
      tools.addEventListener("keydown", function(event) {
        var buttons = shown();
        var here = buttons.indexOf(event.target);
        var next = { ArrowRight: here + 1, ArrowLeft: here - 1, Home: 0, End: buttons.length - 1 }[event.key];
        if (next === undefined) { return; }
        event.preventDefault();
        buttons[(next + buttons.length) % buttons.length].focus();
      });
    }

    return {
      show: show,
      open: function() { return open; },
      // Which formats the cursor is in.
      refresh: function(inLink) {
        formats.forEach(function(button) {
          var on = false;
          try { on = document.queryCommandState(button.dataset.command); } catch (error) { /* no cursor yet */ }
          button.setAttribute("aria-pressed", String(on));
        });
        var link = tools.querySelector("[data-row=link]");
        link.classList.toggle("is-on", inLink);
        link.setAttribute("aria-label", inLink ? "Edit link" : "Link");
      }
    };
  }

  // The writer's templates, offered while there's nothing written, the one used last first.
  function templateRow(use) {
    var row = document.getElementById("entry-template");
    if (!row) { return function() {}; }

    var LAST = "last-template";
    var picker = document.getElementById("entry-template-picker");
    var show = function() {
      var chosen = picker.selectedOptions[0];
      document.getElementById("entry-template-name").textContent = chosen.textContent;
      document.getElementById("entry-template-preview").textContent = chosen.dataset.preview;
    };
    try {
      var last = localStorage.getItem(LAST);
      if (Array.from(picker.options).some(function(option) { return option.value === last; })) { picker.value = last; }
    } catch (error) { /* storage is turned off */ }
    show();
    picker.addEventListener("change", show);
    document.getElementById("entry-template-use").addEventListener("click", function() {
      try { localStorage.setItem(LAST, picker.value); } catch (error) { /* storage is turned off */ }
      use(picker.selectedOptions[0].dataset.html);
    });

    return function(offered) { row.hidden = !offered; };
  }

  // The day the entry is for. changed() hears when it moves.
  function dayPicker(form, changed) {
    var input = form.querySelector(".pickadate");
    var editing = document.getElementById("entry_date").form.querySelector("[name=_method]") !== null;
    var note = document.getElementById("entry-day-note");
    var tomorrow = new Date();
    tomorrow.setDate(tomorrow.getDate() + 1);
    var $input = $(input).pickadate({ format: "mmmm d, yyyy", selectYears: true, selectMonths: true, max: tomorrow, clear: "" });
    var picker = $input.pickadate("picker");
    var opened = picker.get("select", "yyyy-mm-dd");
    var shown = opened;
    var day = function() { return picker.get("select", "yyyy-mm-dd"); };

    var show = function() {
      var date = toDate(day());
      form.querySelector(".j-date-long").textContent = date.toLocaleDateString("en-US", { weekday: "long", month: "long", day: "numeric", year: "numeric" });
      form.querySelector(".j-date-short").textContent = date.toLocaleDateString("en-US", { month: "short", day: "numeric", year: "numeric" });
    };
    // Said before saving: a day has one entry, so words for a day that has one go at its end.
    var check = function() {
      var asked = day();
      note.hidden = true;
      if (editing && asked === opened) { return; }

      fetch(form.dataset.dayUrl + "?date=" + asked, { headers: { Accept: "application/json" } })
        .then(function(response) { return response.ok ? response.json() : {}; })
        .then(function(answer) { if (asked === day()) { note.hidden = !answer.written; } })
        .catch(function() { /* offline: it's only a note */ });
    };

    // The picker's own event, or a date an AI assistant filled in.
    $input.on("change", function() {
      if (!day()) { return picker.set("select", shown, { format: "yyyy-mm-dd" }); } // the Delete key clears it
      var typed = new Date(input.value);
      if (!isNaN(typed) && typed.toDateString() !== toDate(day()).toDateString()) { return picker.set("select", typed); }
      if (day() === shown) { return; }

      shown = day();
      show();
      check();
      changed();
    });

    return {
      value: day,
      opened: opened,
      picking: function() { return picker.get("open"); },
      set: function(date) { if (date !== day()) { picker.set("select", date, { format: "yyyy-mm-dd" }); } }
    };
  }

  // Cancel leaves at once when nothing would be lost. Otherwise it asks, under the button. read() is
  // what a draft would keep. A Free account's Edit has no drafts or photos. Returns whether they left.
  function leaving(read, drafts, photos) {
    var cancel = document.getElementById("entry-cancel");
    var menu = document.getElementById("entry-leave");
    var left = false;
    var leave = function() {
      left = true;
      // Back, so the page they came from is where they left it.
      var cameFrom = DABBLE.writesInPlace() || (document.referrer === cancel.href && history.length > 1);
      if (cameFrom) { history.back(); } else { location.href = cancel.href; }
    };

    // A second click closes the menu, which the press has already done by the time of the click.
    var closing = false;
    cancel.addEventListener("pointerdown", function() { closing = Boolean(menu.showPopover) && menu.matches(":popover-open"); });
    cancel.addEventListener("click", function(event) {
      if (event.metaKey || event.ctrlKey || event.shiftKey) { return; }
      event.preventDefault();
      if (closing) { return closing = false; }
      var kept = Boolean(drafts && read());
      var photosToo = Boolean(photos && photos.changed());
      if (!read() && !photosToo) { return drafts ? drafts.discard().then(leave) : leave(); }
      if (!menu.showPopover) { return confirm("Leave without saving?") ? leave() : undefined; }

      document.getElementById("entry-leave-draft").hidden = !kept;
      document.getElementById("entry-leave-photos").hidden = !kept || !photosToo;
      menu.togglePopover();
    });
    document.getElementById("entry-leave-draft").addEventListener("click", function() {
      drafts.save().then(function(kept) {
        if (kept) { return leave(); }

        menu.hidePopover();
        complain("This browser couldn't keep a draft. Save the entry, or copy your words before you leave.");
      });
    });
    document.getElementById("entry-leave-discard").addEventListener("click", function() {
      if (drafts) { drafts.discard().then(leave); } else { leave(); }
    });

    return function() { return left; };
  }

  // Escape closes what's open, one thing at a time. With nothing open, it's Cancel. closeOne() closes
  // something and says whether there was anything. back() goes back to the words.
  function escaping(form, date, closeOne, back) {
    var menu = document.getElementById("entry-leave");
    var asking = function() { return Boolean(menu.showPopover) && menu.matches(":popover-open"); };

    document.addEventListener("keydown", function(event) {
      if (event.key !== "Escape" || event.isComposing || event.keyCode === 229) { return; }
      if (!form.isConnected || form.classList.contains("is-saving") || event.target.matches("select")) { return; }
      if (event.repeat) { return event.preventDefault(); } // one press, one step
      if (asking() || date.picking()) { return; } // they close by themselves
      event.preventDefault();
      if (closeOne()) { return; }

      document.getElementById("entry-cancel").click();
      if (!asking()) { return; }

      menu.focus();
      menu.addEventListener("toggle", function closed(change) {
        if (change.newState !== "closed") { return; }
        menu.removeEventListener("toggle", closed);
        if (!document.activeElement.matches("input, a, button")) { back(); }
      });
    }, true); // before a key does anything else
  }

  // One save at a time, and none without words or a photo. Returns [clear, ready]: one clears what it
  // complained about, the other makes the button work, or not.
  function saving(form, words, photos) {
    var save = form.querySelector("button[type=submit]");
    var ready = function(on) {
      form.classList.remove("is-saving");
      save.disabled = !on;
      save.textContent = "Save";
    };

    form.addEventListener("submit", function(event) {
      if (words && words.blank()) {
        if (!photos.any()) {
          event.preventDefault();
          complain(form.querySelector("[name=_method]")
            ? "There's nothing left to save. To delete this entry, cancel and choose Delete from its menu."
            : "Write a few words or add a photo first.");
          return words.focus();
        }
        document.getElementById("entry_entry").value = ""; // not the empty paragraph the editor keeps
      }
      form.classList.add("is-saving");
      save.disabled = true;
      save.textContent = "Saving…";
    });
    Offline.on("down", function() { save.disabled = true; });
    Offline.on("up", function() { ready(true); });

    return [function() { document.getElementById("entry-problem").hidden = true; }, ready];
  }

  // Going back can bring this page back just as it was. If it was left or its entry was saved, it's
  // opened again instead: nothing is saved twice, and a discarded draft is gone. Otherwise the save
  // didn't work, so the button does again.
  function returning(finished, ready) {
    var form = document.getElementById("entry-editor");
    window.addEventListener("pageshow", function(event) {
      if (!event.persisted || !form.isConnected) { return; }
      finished() ? location.reload() : ready(true);
    });
  }

  window.DABBLE.pages.Entries_new = window.DABBLE.pages.Entries_create = function(){
    // Write on a Free account (entries/new_today) is a page of its own.
    if (document.getElementById("today-entry")) { return DABBLE.todayEntry(); }

    var form = document.getElementById("entry-editor");
    var isNew = form.dataset.draft === "new";
    var refresh = function() {}; // once everything is here
    var photosChanged = function() {};
    var words, tags, tools, drafts;

    if (!document.getElementById("entry-tools")) { // Edit on a Free account changes only the date
      var opened = dayPicker(form, function() {});
      escaping(form, opened, function() { return false; }, function() {});
      DABBLE.saveShortcut(form);
      return returning(leaving(function() { return opened.value() !== opened.opened; }), saving(form)[1]);
    }

    var photos = DABBLE.photoPicker(form.querySelector(".j-photo-picker"), function() { photosChanged(); });
    document.getElementById("entry-photos").addEventListener("click", photos.choose);
    words = DABBLE.entryWords(document.getElementById("entry_entry"), {
      changed: function() { refresh(true); },
      moved: function() { refresh(); },
      key: function(event) {
        if ((event.metaKey || event.ctrlKey) && !event.shiftKey && !event.altKey && event.key.toLowerCase() === "k") {
          event.preventDefault();
          return tools.show("link");
        }
        tags.key(event);
      },
      photos: function(files) { photos.add(files); }
    });
    DABBLE.entryLists(words);
    tags = DABBLE.entryTags(words, form.dataset.tagsUrl);
    var close = function() { tools.show(null); };
    var link = DABBLE.entryLink(words, close);
    var offerTemplate = templateRow(function(html) {
      words.edit(function() { words.node.innerHTML = html; });
      var blank = Array.from(words.node.children).find(function(line) { return !line.textContent.trim(); });
      if (blank) { words.put(blank, 0); } else { words.focus(); }
    });
    var closePrompts = function() {};
    var prompting = false;
    var untouched = function() { return words.blank() && !words.node.querySelector("li, hr"); };
    var rowsChanged = function() { offerTemplate(untouched() && !tools.open() && !prompting); };
    tools = toolbar(words, {
      link: link,
      tags: tags,
      changed: function() {
        if (tools && tools.open()) { closePrompts(); }
        if (tools) { rowsChanged(); }
      }
    });
    closePrompts = DABBLE.prompts(function(question) { insertPrompt(words, question); }, function(open) {
      prompting = open;
      if (open && tools.open()) { close(); }
      rowsChanged();
    });

    var save = saving(form, words, photos);
    var clearProblem = save[0];

    var ask = function() {
      var today = form.dataset.today;
      var days = Math.round((toDate(today) - toDate(date.value())) / 86400000);
      var on = toDate(date.value()).toLocaleDateString("en-US", { weekday: "long", month: "long", day: "numeric" });
      words.ask(days === 0 ? "How has today been?" : days === 1 ? "How was yesterday?" : days < 0 ? "What's ahead?" : "How was " + on + "?");
    };
    var date = dayPicker(form, function() {
      ask();
      if (drafts) { drafts.changed(); }
    });
    ask();

    // What a draft keeps (drafts.js).
    var show = function(html, day) {
      words.set(html);
      if (day) { date.set(day); }
    };
    var outdated = function(draft) { return draft.version !== form.dataset.draftVersion; };
    var before = words.html();
    var read = function() {
      var text = words.html();
      // After a save that failed, the page opens with words that aren't saved yet (draftUnsaved).
      var same = isNew ? untouched() : !form.dataset.draftUnsaved && text === before && date.value() === date.opened;
      if (same) { return null; }

      // An edit keeps its day only when the writer moved it, so it can't undo a move made elsewhere.
      var day = isNew || form.dataset.draftUnsaved || date.value() !== date.opened ? date.value() : null;
      return { text: text, html: true, date: day, photos: photos.picked(), version: form.dataset.draftVersion };
    };
    drafts = DABBLE.drafts.keep(form, {
      read: read,
      // A new entry's comes back to Write, or to its own day. An edit's always does, unless the
      // entry already says the same.
      accepts: function(draft) {
        if (isNew) { return form.dataset.dayChosen !== "true" || draft.date === date.opened; }
        return !outdated(draft) || DABBLE.drafts.toText(draft) !== DABBLE.drafts.toText({ text: before, html: true });
      },
      write: function(draft) {
        // Both are kept when the entry has new words too, from an emailed reply or the phone.
        var both = !isNew && outdated(draft);
        show((both ? before + "<hr>" : "") + DABBLE.drafts.toHtml(draft), draft.date);
        form.querySelector(".j-draft-outdated").hidden = !both;
      },
      reset: function() { show(before, date.opened); }
    });
    var left = leaving(read, drafts, photos);
    escaping(form, date, function() {
      if (tags.closeOffer()) { return true; }
      if (tools.open()) { close(); return true; }
      if (prompting) { closePrompts(); return true; }
      return false;
    }, function() { words.focus(); });
    DABBLE.saveShortcut(form);
    // Cmd+Option+3 adds the tags that match. With none to add, it opens the row, which says what there is.
    document.addEventListener("keydown", function(event) {
      if (!form.isConnected || !DABBLE.shortcuts.isModAlt(event, 3)) { return; }
      event.preventDefault();
      if (event.repeat) { return; }
      tags.addMatches().then(function(added) {
        if (!added && tools.open() !== "tags") { tools.show("tags"); }
      });
    });
    returning(function() { return left() || Boolean(drafts && drafts.saved()); }, save[1]);

    refresh = function(typed) {
      tools.refresh(link.here());
      tags.offer();
      if (!typed) { return; }

      rowsChanged();
      tags.refresh();
      clearProblem();
      if (drafts) { drafts.changed(); }
    };
    photosChanged = clearProblem;
    rowsChanged();

    var text = document.getElementById("entry-text");
    DABBLE.entryScreen(document.querySelector(".entry-page"), text, words.caret);
    // The words fill the white space. A tap at its very edge, beside them, is for writing too.
    text.addEventListener("click", function(event) { if (event.target === text) { words.focus(); } });
    // Edit on a phone doesn't: the keyboard would cover half of what's there to read.
    if (isNew ? DABBLE.opensWriting() : window.matchMedia("(pointer: fine)").matches) { words.focus(); }
  };

}());
