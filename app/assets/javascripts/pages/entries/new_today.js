// Write on a Free account (entries/new_today): the prompts, the templates, drafts, and one save at a
// time.
(function(){
  window.DABBLE.todayEntry = function(){
    var form = document.getElementById("today-entry-form");
    var body = document.getElementById("today-entry-body");
    var save = form.querySelector("button[type=submit]");

    var takesCursor = DABBLE.opensWriting();
    if (takesCursor) { body.focus({ preventScroll: true }); }

    // Puts a prompt on a line of its own where the writer is, with the cursor under it for the
    // answer, as in the iPhone app.
    var insert = function(question) {
      var text = body.value;
      var cursor = body.selectionEnd;
      var start = text.slice(0, cursor).lastIndexOf("\n") + 1;
      var end = (text + "\n").indexOf("\n", cursor);
      var above = (text.slice(start, end).trim() ? text.slice(0, end) : text.slice(0, start)).trimEnd();
      var below = text.slice(end).replace(/^\s*\n/, "");
      var added = (above ? above + "\n\n" : "") + question + "\n";
      body.value = added + (below ? "\n\n" + below : "");
      body.setSelectionRange(added.length, added.length);
      body.focus();
      body.dispatchEvent(new Event("input", { bubbles: true }));
    };

    var prompting = false;
    var closePrompts = DABBLE.prompts(insert, function(open) {
      prompting = open;
      offerTemplates();
    }, function() {
      // With nothing here to lose, the page opens again, to offer a template they added.
      if (body.value.trim()) { return; }
      var address = new URL(location.href);
      address.searchParams.delete("answer");
      history.replaceState(history.state, "", address);
      location.reload();
    });

    // Templates are offered while there's nothing written.
    var templates = document.getElementById("today-entry-templates");
    var offerHint = DABBLE.templateHint(function(hadCursor) { if (hadCursor) { body.focus(); } });
    var offerTemplates = function() {
      var blank = body.value.trim() === "";
      if (templates) { templates.hidden = !blank; }
      offerHint(blank && !prompting);
    };
    offerTemplates();
    if (templates) {
      var picker = document.getElementById("today-entry-template");
      picker.addEventListener("change", function() {
        body.value = picker.value;
        picker.selectedIndex = 0;
        offerTemplates();
        if (drafts) { drafts.changed(); }
        body.focus();
        body.setSelectionRange(0, 0);
      });
    }

    // Yesterday's draft is still yesterday's entry, as it would be in a tab left open past midnight.
    // An older one becomes today's.
    var date = document.getElementById("today-entry-date");
    var day = document.getElementById("today-entry-day");
    var help = document.getElementById("today-entry-help");
    var today = date.value;
    var setDay = function(to) {
      date.value = to;
      day.textContent = new Date(to + "T12:00:00").toLocaleDateString("en-US", { weekday: "long", month: "long", day: "numeric" });
      if (help) { help.hidden = to !== today; }
    };
    var prompted = null; // the prompt from Today with no answer yet: not worth keeping
    var read = function() {
      if (!body.value.trim() || body.value === prompted) { return null; }
      return { text: body.value, date: date.value };
    };
    var drafts = DABBLE.drafts.keep(form, {
      read: read,
      accepts: function() { return true; },
      write: function(draft) {
        body.value = DABBLE.drafts.toText(draft);
        setDay(draft.date === form.dataset.yesterday ? draft.date : today);
        offerTemplates();
      },
      reset: function() {
        body.value = "";
        setDay(today);
        closePrompts();
        offerTemplates();
        body.focus();
      }
    });

    // The prompt that was tapped on Today, at the end, unless it's in a restored draft already.
    // Yesterday's draft isn't the place for it.
    (drafts ? drafts.ready : Promise.resolve()).then(function() {
      var question = form.dataset.answer;
      if (!question || date.value !== today || body.value.indexOf(question) !== -1) { return; }

      var clean = !read();
      body.setSelectionRange(body.value.length, body.value.length);
      insert(question);
      if (clean) { prompted = body.value; }
      if (!takesCursor) { body.blur(); }
    });

    body.addEventListener("input", function() {
      body.setCustomValidity("");
      offerTemplates();
    });
    form.addEventListener("submit", function(event) {
      if (!body.value.trim()) {
        event.preventDefault();
        body.setCustomValidity("Write a few words first.");
        body.reportValidity();
        return;
      }
      form.classList.add("is-saving");
      save.disabled = true;
      save.textContent = "Saving…";
    });
    DABBLE.saveShortcut(form);
    // Back from the entry page: the button works again.
    window.addEventListener("pageshow", function(event) {
      if (!event.persisted) { return; }
      form.classList.remove("is-saving");
      save.disabled = false;
      save.textContent = "Save";
    });
  };
})();
