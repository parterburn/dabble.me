// Write on a Free account (entries/new_today): the prompts, the templates, and one save at a time.
(function(){
  window.DABBLE.todayEntry = function(){
    var form = document.getElementById("today-entry-form");
    var body = document.getElementById("today-entry-body");
    var save = form.querySelector("button[type=submit]");

    // On a phone this would cover half the page with the keyboard.
    if (window.matchMedia("(pointer: fine)").matches) { body.focus({ preventScroll: true }); }

    // The light bulb shows a prompt, and another one each time it's opened.
    var bulb = document.getElementById("today-entry-bulb");
    if (bulb) {
      var panel = document.getElementById("today-entry-prompts");
      var field = document.getElementById("today-entry-prompt");
      var prompts = Array.from(panel.querySelectorAll("[data-prompt]"));
      var current = -1;
      bulb.hidden = false;
      bulb.addEventListener("click", function() {
        panel.hidden = !panel.hidden;
        field.disabled = panel.hidden;
        bulb.setAttribute("aria-expanded", String(!panel.hidden));
        if (panel.hidden) { return; }

        current = (current + 1) % prompts.length;
        prompts.forEach(function(prompt, index) { prompt.hidden = index !== current; });
        field.value = prompts[current].getAttribute("data-prompt");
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
        body.focus();
        body.setSelectionRange(0, 0);
      });
    }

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
