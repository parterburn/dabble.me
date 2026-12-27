// Unsaved writing, kept in this browser until it's saved, so a closed tab or an expired sign-in
// doesn't lose it (DraftStore does this in the iPhone app). It's encrypted with a key that only the
// writer's signed-in pages have (DraftKey), and logging out deletes it (forget_browser_storage).
// Photos aren't kept: they're too big for this kind of storage.
(function(){
  window.DABBLE = window.DABBLE || {};

  var PREFIX = "draft:";
  var SENT = "draft-sent";
  var SAVED = "draft-saved";

  function toBase64(bytes) {
    return btoa(Array.from(bytes, function(byte) { return String.fromCharCode(byte); }).join(""));
  }

  function fromBase64(text) {
    return Uint8Array.from(atob(text), function(character) { return character.charCodeAt(0); });
  }

  function lock(key, draft) {
    var iv = crypto.getRandomValues(new Uint8Array(12));
    return crypto.subtle.encrypt({ name: "AES-GCM", iv: iv }, key, new TextEncoder().encode(JSON.stringify(draft)))
      .then(function(locked) { return toBase64(iv) + "." + toBase64(new Uint8Array(locked)); });
  }

  // Resolves to null for anything this key didn't lock, such as another account's draft.
  function unlock(key, name) {
    return Promise.resolve().then(function() {
      var parts = localStorage.getItem(name).split(".");
      return crypto.subtle.decrypt({ name: "AES-GCM", iv: fromBase64(parts[0]) }, key, fromBase64(parts[1]));
    }).then(function(plain) {
      return { name: name, draft: JSON.parse(new TextDecoder().decode(plain)) };
    }).catch(function() { return null; });
  }

  DABBLE.drafts = {
    // A draft is { text, html, date, photos }: `html` says whether the text is formatted (PRO's
    // editor) or plain (a Free account's), and the date is YYYY-MM-DD. Either page can put back the
    // other's, since a plan can change with a draft waiting.
    toHtml: function(draft) {
      if (draft.html) { return draft.text; }

      var holder = document.createElement("div");
      return draft.text.split(/\n{2,}/).map(function(paragraph) {
        holder.textContent = paragraph;
        return "<p>" + holder.innerHTML.replace(/\n/g, "<br>") + "</p>";
      }).join("");
    },

    toText: function(draft) {
      if (!draft.html) { return draft.text; }

      // Parsed away from the page, so nothing in it loads or runs.
      var body = new DOMParser().parseFromString(draft.text, "text/html").body;
      body.querySelectorAll("a[href]").forEach(function(link) {
        var address = link.getAttribute("href");
        if (link.textContent.trim() !== address) { link.append(" (" + address + ")"); }
      });
      body.querySelectorAll("br, li, tr").forEach(function(line) { line.after("\n"); });
      body.querySelectorAll("p, div, ul, ol, table, blockquote, pre, hr, h1, h2, h3, h4, h5, h6").forEach(function(block) {
        block.before("\n\n");
        block.after("\n\n");
      });
      return body.textContent.replace(/\n{3,}/g, "\n\n").trim();
    },

    // Keeps what's written in a form with draft_data. The page's `editor` has:
    //   read()          what's there to keep, or null when nothing's been written or changed
    //   join(html)      puts words at the end (with added)
    //   accepts(draft)  whether a draft belongs on this page
    //   write(draft)    puts one back
    //   reset()         puts the page back as it opened
    //   added()         on an entry's page, what's been typed since it opened (optional)
    //   adopt(drafts)   on an entry's page, what to do with new entries' drafts: returns { joined, there },
    //                   the ones it added to the entry and the ones that were in it already (optional)
    // Returns null where drafts can't be kept. Otherwise:
    //   changed()  to call after a change the form doesn't hear about
    //   save()     keeps it now, and resolves to whether it could
    //   ready      resolves once a draft that was waiting is back
    //   saved()    whether the server has saved what this page sent
    //   discard()  deletes it and keeps no more, for a writer who is leaving
    keep: function(form, editor) {
      if (!form.dataset.draftKey || !window.crypto || !crypto.subtle) { return null; }

      var isNew = form.dataset.draft === "new";
      // Each new entry has its own name, so two in progress never replace each other.
      var name = PREFIX + (isNew ? "new-" + Date.now().toString(36) : form.dataset.draft);
      var restoredNote = form.querySelector(".j-draft-restored");
      var status = form.querySelector(".j-draft-status");
      var failed = form.querySelector(".j-draft-failed");
      var timer;
      var discarded = false;
      var saving = Promise.resolve();
      var key = crypto.subtle.importKey("raw", fromBase64(form.dataset.draftKey), "AES-GCM", false, ["encrypt", "decrypt"]);

      var save = function() {
        clearTimeout(timer);
        timer = null;
        var draft = discarded ? null : editor.read();
        var to = name;
        // One at a time, in order: an older one never lands on top of a newer one.
        saving = saving.then(function() {
          if (!draft) {
            localStorage.removeItem(to);
            status.hidden = failed.hidden = true;
            return true;
          }
          draft.savedAt = Date.now();
          return key.then(function(key) { return lock(key, draft); }).then(function(locked) {
            localStorage.setItem(to, locked);
            status.hidden = false;
            failed.hidden = true;
            return true;
          });
        }).catch(function() { // no room, or storage is turned off
          status.hidden = true;
          failed.hidden = !draft;
          return false;
        });
        return saving;
      };

      var changed = function() {
        clearTimeout(timer);
        timer = setTimeout(save, 400);
      };

      // typed: what was written before the draft was back, which goes after it.
      var restore = function(found, typed) {
        var here = editor.read();
        name = found.name;
        // Already here: the browser put the words back after a reload, or the save didn't work.
        if (here && here.text === found.draft.text) {
          status.hidden = false;
          return;
        }

        editor.write(found.draft);
        if (typed) { editor.join(typed); }
        restoredNote.hidden = false;
        restoredNote.querySelector(".j-draft-photos").hidden = !found.draft.photos;
      };

      var waiting = function(wanted) {
        return key.then(function(key) {
          return Promise.all(Object.keys(localStorage).filter(wanted).map(function(name) { return unlock(key, name); }));
        }).then(function(drafts) { return drafts.filter(Boolean); });
      };
      var fromNew = function(other) { return other.indexOf(PREFIX + "new-") === 0; };

      // The words are in this page's draft from then on, once it's kept.
      var adopt = function(drafts) {
        drafts.sort(function(a, b) { return a.draft.savedAt - b.draft.savedAt; });
        var adopted = editor.adopt(drafts.map(function(found) { return found.draft; }));
        var done = adopted.joined.concat(adopted.there);
        if (!done.length) { return; }

        if (adopted.joined.length) { restoredNote.hidden = false; }
        if (adopted.joined.some(function(draft) { return draft.photos; })) { restoredNote.querySelector(".j-draft-photos").hidden = false; }
        return save().then(function(kept) {
          if (!kept) { return; }
          drafts.forEach(function(found) { if (done.indexOf(found.draft) !== -1) { localStorage.removeItem(found.name); } });
        });
      };

      var ready = waiting(isNew ? fromNew : function(other) { return other === name; }).then(function(drafts) {
        var here = editor.read();
        var typed = !here || !editor.added ? "" : editor.added();
        var found = drafts.filter(function(found) {
          return editor.accepts(found.draft) && (!here || typed || here.text === found.draft.text);
        }).sort(function(a, b) { return b.draft.savedAt - a.draft.savedAt; })[0];
        if (found) { restore(found, typed); }
        if (editor.adopt) { return waiting(fromNew).then(adopt); }
      }).catch(function() {});

      restoredNote.querySelector(".j-draft-discard").addEventListener("click", function() {
        if (!confirm("Delete this draft?")) { return; }
        editor.reset();
        restoredNote.hidden = true;
        save();
      });

      form.addEventListener("input", changed);
      form.addEventListener("change", changed);
      document.addEventListener("visibilitychange", function() {
        if (document.visibilityState === "hidden" && timer) { save(); }
      });
      form.addEventListener("submit", function(event) {
        if (event.defaultPrevented) { return; }
        save();
        try {
          sessionStorage.setItem(SENT, name);
          sessionStorage.removeItem(SAVED);
        } catch (error) { /* storage is turned off */ }
      });

      return {
        changed: changed,
        save: save,
        ready: ready,
        saved: function() {
          try { return sessionStorage.getItem(SAVED) === name; } catch (error) { return false; }
        },
        discard: function() {
          discarded = true;
          return save();
        }
      };
    },

    // After a save, the server's next page says so (flash[:entry_saved]). Until then the draft stays,
    // in case the save failed or the sign-in had expired.
    clearSent: function() {
      try {
        var name = sessionStorage.getItem(SENT);
        sessionStorage.removeItem(SENT);
        if (!name || !document.querySelector("meta[name='entry-saved']")) { return; }

        sessionStorage.setItem(SAVED, name);
        localStorage.removeItem(name);
      } catch (error) { /* storage is turned off */ }
    }
  };
})();
