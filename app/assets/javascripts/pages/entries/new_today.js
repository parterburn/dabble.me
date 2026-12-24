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

    // The light bulb shows a prompt, and Another the next one.
    var bulb = document.getElementById("today-entry-bulb");
    if (bulb) {
      var panel = document.getElementById("today-entry-prompts");
      var field = document.getElementById("today-entry-prompt");
      var another = document.getElementById("today-entry-another");
      var prompts = Array.from(panel.querySelectorAll("[data-prompt]"));
      var current = 0;
      var show = function(open) {
        panel.hidden = !open;
        field.disabled = !open;
        bulb.setAttribute("aria-expanded", String(open));
        prompts.forEach(function(prompt, index) { prompt.hidden = index !== current; });
        field.value = prompts[current].getAttribute("data-prompt");
        changed();
      };
      // A draft's prompt, which may not be among today's.
      var showDrafted = function(drafted) {
        current = prompts.findIndex(function(prompt) { return prompt.getAttribute("data-prompt") === drafted.id; });
        if (current < 0) {
          var added = prompts[0].cloneNode();
          added.setAttribute("data-prompt", drafted.id);
          added.textContent = drafted.text;
          prompts[0].after(added);
          current = prompts.push(added) - 1;
        }
        show(true);
      };
      bulb.hidden = false;
      another.hidden = prompts.length < 2;
      bulb.addEventListener("click", function() { show(panel.hidden); });
      another.addEventListener("click", function() {
        current = (current + 1) % prompts.length;
        show(true);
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
    var today = { date: date.value, day: day.textContent };
    var setDay = function(to) {
      date.value = to.date;
      day.textContent = to.day;
      if (help) { help.hidden = to.date !== today.date; }
    };
    changed = DABBLE.drafts.keep(form, {
      read: function() {
        if (!body.value.trim()) { return null; }
        var prompt = bulb && !panel.hidden ? { id: field.value, text: prompts[current].textContent } : null;
        return { text: body.value, date: date.value, day: day.textContent, prompt: prompt };
      },
      accepts: function() { return true; },
      write: function(draft) {
        body.value = draft.text;
        setDay(draft.date === form.dataset.yesterday ? draft : today);
        if (bulb && draft.prompt) { showDrafted(draft.prompt); }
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
