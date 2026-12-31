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

  // What a writer added at the end of an entry: whole lines, or more of its last one. Null when they
  // changed anything else.
  function addedTo(before, now) {
    // Loose words, as in an emailed entry, count as a line: the editor makes them one once they're touched.
    var parse = function(html) {
      var lines = [];
      var loose = null;
      Array.from(new DOMParser().parseFromString(html, "text/html").body.childNodes).forEach(function(node) {
        if (node.nodeType === Node.ELEMENT_NODE && node.matches("p, div, ul, ol, table, blockquote, pre, hr, h1, h2, h3, h4, h5, h6")) {
          loose = null;
          return lines.push(node);
        }
        if (!loose && node.nodeType === Node.TEXT_NODE && !node.textContent.trim()) { return; }
        if (!loose) { lines.push(loose = document.createElement("p")); }
        loose.append(node);
      });
      return lines;
    };
    var old = parse(before);
    var all = parse(now);
    var last = old.length - 1;
    var holder = document.createElement("div");

    if (old.some(function(line) { return line.textContent.trim(); })) {
      if (!old.slice(0, last).every(function(line, index) { return line.isEqualNode(all[index]); })) { return null; }

      var rest = all.slice(old.length);
      if (!old[last].isEqualNode(all[last])) {
        var more = all[last];
        if (!more || more.nodeName !== old[last].nodeName || more.innerHTML.indexOf(old[last].innerHTML) !== 0) { return null; }
        more.innerHTML = more.innerHTML.slice(old[last].innerHTML.length);
        rest.unshift(more);
      }
      all = rest;
    }
    if (all[0] && all[0].nodeName === "HR") { all.shift(); } // it's put back where they go
    holder.append.apply(holder, all);
    return holder.textContent.trim() || holder.querySelector("li, hr") ? holder.innerHTML : "";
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

    // The formats' own row, on a phone. It stays until it's put away here.
    var format = document.getElementById("entry-format");
    format.addEventListener("click", function() {
      var formatting = tools.classList.toggle("is-formatting");
      format.setAttribute("aria-expanded", String(formatting));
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
    var moves = form.querySelector("[name=_method]") !== null && !form.dataset.writing;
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
    // Said before Edit moves an entry: a day has one, so these words go at the end of the one there.
    var check = function() {
      var asked = day();
      note.hidden = true;
      if (!moves || asked === opened) { return; }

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
      if (document.querySelector("dialog[open]")) { return; } // it closes by itself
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
  function saving(form, words, photos, elsewhere) {
    var save = form.querySelector("button[type=submit]");
    var ready = function(on) {
      form.classList.remove("is-saving");
      save.disabled = !on;
      save.textContent = "Save";
    };

    form.addEventListener("submit", function(event) {
      // Another day is on its way here.
      if (elsewhere && elsewhere()) {
        event.preventDefault();
        return event.stopImmediatePropagation();
      }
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

  // carried: { html, files } from the day the writer was on before this one.
  function openEditor(carried) {
    // Write on a Free account (entries/new_today) is a page of its own.
    if (document.getElementById("today-entry")) { return DABBLE.todayEntry(); }

    var form = document.getElementById("entry-editor");
    var isNew = form.dataset.draft === "new";
    var writing = Boolean(form.dataset.writing); // Write, on a day that has an entry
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
    var offerHint = DABBLE.templateHint(function(hadCursor) { if (hadCursor) { words.focus(); } });
    var rowsChanged = function() {
      var offered = untouched() && !tools.open() && !prompting;
      offerTemplate(offered);
      // Following it leaves this page, which would lose photos.
      offerHint(offered && !photos.picked(), date && date.value());
    };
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
    }, function() {
      // With nothing here to lose, the page opens again, on the same day, to offer a template they added.
      if (!isNew || !untouched() || photos.changed()) { return; }
      var address = new URL(location.href);
      address.searchParams.set("day", date.value());
      address.searchParams.delete("answer");
      history.replaceState(history.state, "", address);
      location.reload();
    });

    var save = saving(form, words, photos, function() { return writing && date.value() !== date.opened; });
    var clearProblem = save[0];

    var ask = function() {
      var today = form.dataset.today;
      var days = Math.round((toDate(today) - toDate(date.value())) / 86400000);
      var on = toDate(date.value()).toLocaleDateString("en-US", { weekday: "long", month: "long", day: "numeric" });
      words.ask(days === 0 ? "How has today been?" : days === 1 ? "How was yesterday?" : days < 0 ? "What's ahead?" : "How was " + on + "?");
    };
    var date = dayPicker(form, function() {
      ask();
      rowsChanged();
      if (isNew || (writing && date.value() !== date.opened)) { openDay(date.value()); } else if (writing) { save[1](true); }
      if (drafts && !writing) { drafts.changed(); }
    });
    ask();

    // What goes along to another day, or null when it can't be told from the entry that's here.
    var carry = function() {
      var html = isNew ? (untouched() ? "" : words.html()) : photos.removing() ? null : addition();
      return html === null ? null : { html: html, files: photos.files() };
    };
    var stay = function(why) {
      date.set(date.opened);
      if (why) { complain(why); }
    };
    var following = false; // going to a waiting draft's day, which the writer didn't pick
    // Write on another day opens its entry, or a new one, here. What's been written goes along. A new
    // entry stays as it is for another day without one, and when that day can't be looked up: saving
    // adds to the day's entry anyway.
    var openDay = function(day) {
      var address = "/entries/new?day=" + day;
      var picked = !following;
      save[1](false); // no saving this entry under that day
      DABBLE.loadWrite(address).then(function(page) {
        if (!form.isConnected || left() || date.value() !== day) { return; }

        save[1](true);
        if (isNew && page.getElementById("entry-editor").dataset.draft === "new") { return; }
        if (!picked && (read() || photos.changed())) { return stay(); }
        if (!carry()) { return stay("Save your changes to this entry first, then pick another day."); }

        return (drafts ? drafts.discard() : Promise.resolve()).then(function() {
          var going = carry();
          var here = document.querySelector(".entry-page");
          var there = page.querySelector(".entry-page");
          going.restored = !here.querySelector(".j-draft-restored").hidden;
          there.querySelector("#entry-cancel").setAttribute("href", document.getElementById("entry-cancel").getAttribute("href"));
          [".j-draft-restored", ".j-draft-photos"].forEach(function(note) {
            there.querySelector(note).hidden = here.querySelector(note).hidden;
          });
          here.replaceWith(there);
          document.title = page.title;
          history.replaceState(history.state, "", address);
          openEditor(going);
        });
      }).catch(function() {
        if (!form.isConnected || date.value() !== day) { return; }
        save[1](true);
        if (!writing) { return; }
        var going = carry();
        // The usual way does it when this page is from before a deploy.
        if (navigator.onLine && !left() && going && !going.html && !going.files.length) { return location.href = address; }
        stay(picked && "That day couldn't be opened. Save this entry, then try again.");
      });
    };
    // Words for the end of what's here, after a line, as when the server joins them.
    var replaced = false; // which takes the cursor out of the words
    var join = function(html) {
      replaced = true;
      words.set((untouched() ? "" : words.html() + "<hr>") + html);
    };
    // Whether the entry that opened has these words, as lines of their own. A save can work without this
    // browser hearing of it.
    var has = function(draft) {
      var text = function(draft) { return "\n\n" + DABBLE.drafts.toText(draft).trim() + "\n\n"; };
      return text({ text: before, html: true }).indexOf(text(draft)) !== -1;
    };

    // What a draft keeps (drafts.js).
    var show = function(html, day) {
      replaced = true;
      words.set(html);
      if (day) { date.set(day); }
    };
    var outdated = function(draft) { return draft.version !== form.dataset.draftVersion; };
    var before = words.html();
    // Null too when the page opened with words that aren't saved yet: they'd be left out of what was added.
    var addition = function() { return form.dataset.draftUnsaved ? null : addedTo(before, words.html()); };
    var prompted = null; // what's here with that question and nothing else new: not worth keeping
    var read = function() {
      var text = words.html();
      if (text === prompted) { return null; }
      // After a save that failed, the page opens with words that aren't saved yet (draftUnsaved).
      var same = isNew ? untouched() : !form.dataset.draftUnsaved && text === before && (writing || date.value() === date.opened);
      if (same) { return null; }

      // An edit keeps its day only when the writer moved it, so it can't undo a move made elsewhere.
      var day = isNew || form.dataset.draftUnsaved || (!writing && date.value() !== date.opened) ? date.value() : null;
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
        show((both ? before + "<hr>" : "") + DABBLE.drafts.toHtml(draft), writing ? null : draft.date);
        form.querySelector(".j-draft-outdated").hidden = !both;
      },
      reset: function() { show(before, date.opened); },
      join: function(html) { join(html); },
      added: isNew || form.dataset.draftUnsaved ? null : function() {
        var added = addition();
        return added === null ? words.html() : added;
      },
      // New entries' drafts for a day that has an entry by now go at its end, unless they got there
      // already. With nothing else here, Write goes to the day of one that's waiting, as it does
      // when today has no entry.
      adopt: !writing ? null : function(waiting) {
        var here = waiting.filter(function(draft) { return draft.date === date.opened; });
        var joined = here.filter(function(draft) { return !has(draft); });
        joined.forEach(function(draft) { join(DABBLE.drafts.toHtml(draft)); });
        var other = waiting.filter(function(draft) { return draft.date && draft.date !== date.opened; }).pop();
        if (other && !carried && !joined.length && form.dataset.dayChosen !== "true" && !read() && !photos.changed()) {
          following = true;
          date.set(other.date);
          following = false;
        }
        return { joined: joined, there: here.filter(has) };
      }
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
      if (!form.isConnected || document.querySelector("dialog[open]") || !DABBLE.shortcuts.isModAlt(event, 3)) { return; }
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
    photosChanged = function() {
      clearProblem();
      rowsChanged();
    };
    rowsChanged();

    var text = document.getElementById("entry-text");
    DABBLE.entryScreen(document.querySelector(".entry-page"), text, words.caret);
    // The words fill the white space. A tap at its very edge, beside them, is for writing too.
    text.addEventListener("click", function(event) { if (event.target === text) { words.focus(); } });
    var asked = DABBLE.reflectionQuestion(date.opened);
    // Edit on a phone doesn't: the keyboard would cover half of what's there to read.
    var takesCursor = isNew || writing ? DABBLE.opensWriting() : window.matchMedia("(pointer: fine)").matches;
    if (takesCursor) { words.focus(); }
    if (carried) { photos.add(carried.files); }
    // After this day's own draft, so neither replaces the other.
    (drafts ? drafts.ready : Promise.resolve()).then(function() {
      if (carried && carried.html) {
        if (carried.restored && has({ text: carried.html, html: true })) {
          form.querySelector(".j-draft-restored").hidden = true;
        } else {
          join(carried.html);
          text.scrollTop = text.scrollHeight;
        }
      }
      // The prompt that was tapped on Today, or a reflection's question, at the end, unless it's in
      // the entry or its draft already.
      var question = form.dataset.answer || asked;
      if (question && words.node.textContent.indexOf(question) === -1) {
        var clean = !read();
        insertPrompt(words, question);
        if (clean) { prompted = words.html(); }
        if (!takesCursor) { words.node.blur(); }
        text.scrollTop = text.scrollHeight;
      }
      if (!replaced || document.activeElement !== words.node) { return; }
      words.focus();
      text.scrollTop = text.scrollHeight;
    });

    // For the server, if the entry gains words from an email or the phone while this is open.
    if (writing) {
      form.addEventListener("submit", function() {
        var added = addition();
        var field = document.getElementById("entry-added");
        field.disabled = added === null;
        field.value = added || "";
      });
    }
  }

  window.DABBLE.pages.Entries_new = window.DABBLE.pages.Entries_create = function() { openEditor(); };

}());
