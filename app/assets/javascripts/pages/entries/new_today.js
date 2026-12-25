// Write on a Free account (entries/new_today): the prompts, the templates, drafts, and one save at a
// time.
(function(){
  window.DABBLE.todayEntry = function(){
    var form = document.getElementById("today-entry-form");
    var body = document.getElementById("today-entry-body");
    var save = form.querySelector("button[type=submit]");
    var changed = function() {}; // once drafts are kept, saves this one

    // On a phone this would cover half the page with the keyboard.
    if (window.matchMedia("(pointer: fine)").matches) { body.focus({ preventScroll: true }); }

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

    // The light bulb shows a prompt, and another one each time it's opened.
    var bulb = document.getElementById("today-entry-bulb");
    if (bulb) {
      var panel = document.getElementById("today-entry-prompts");
      var prompts = Array.from(panel.querySelectorAll("button"));
      var current = -1;
      var show = function(open) {
        panel.hidden = !open;
        bulb.setAttribute("aria-expanded", String(open));
        prompts.forEach(function(prompt, index) { prompt.hidden = index !== current; });
      };
      var toggle = function() {
        if (panel.hidden) { current = (current + 1) % prompts.length; }
        show(panel.hidden);
      };
      bulb.hidden = false;
      bulb.addEventListener("click", toggle);
      if (bulb.dataset.open) { toggle(); }
      prompts.forEach(function(prompt) {
        prompt.addEventListener("click", function() {
          insert(prompt.querySelector(".j-question").textContent);
          show(false);
        });
      });
    }

    // Templates are offered while there's nothing written.
    var templates = document.getElementById("today-entry-templates");
    var offerTemplates = function() { if (templates) { templates.hidden = body.value.trim() !== ""; } };
    offerTemplates();
    if (templates) {
      var picker = document.getElementById("today-entry-template");
      picker.addEventListener("change", function() {
        body.value = picker.value;
        picker.selectedIndex = 0;
        offerTemplates();
        changed();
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
    changed = DABBLE.drafts.keep(form, {
      read: function() {
        if (!body.value.trim()) { return null; }
        return { text: body.value, date: date.value };
      },
      accepts: function() { return true; },
      write: function(draft) {
        body.value = DABBLE.drafts.toText(draft);
        setDay(draft.date === form.dataset.yesterday ? draft.date : today);
        offerTemplates();
      },
      reset: function() {
        body.value = "";
        setDay(today);
        if (bulb) { show(false); }
        offerTemplates();
        body.focus();
      }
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
      save.disabled = true;
      save.textContent = "Saving…";
    });
    // Back from the entry page: the button works again.
    window.addEventListener("pageshow", function(event) {
      if (event.persisted) { save.disabled = false; save.textContent = "Save"; }
    });
  };
})();
