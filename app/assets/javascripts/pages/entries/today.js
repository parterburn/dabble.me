(function(){
  // On phones the last five days, in the top bar, open this month and year above today.
  function openingMonthAndYear() {
    var button = document.querySelector(".site-header .last-five-days");
    var panel = document.getElementById(button.getAttribute("aria-controls"));
    button.addEventListener("click", function() {
      var open = button.getAttribute("aria-expanded") !== "true";
      button.setAttribute("aria-expanded", open);
      // Further down, browsers keep what's on screen in place, so it would open out of sight.
      document.documentElement.style.overflowAnchor = open ? "none" : "";
      panel.toggleAttribute("data-open", open);
      if (!open) { return; }
      panel.focus({ preventScroll: true }); // it isn't next to the button for a screen reader
      var still = window.matchMedia("(prefers-reduced-motion: reduce)").matches;
      window.scrollTo({ top: 0, behavior: still ? "auto" : "smooth" });
    });
  }

  // The first page after sign-up (entries/_no_entries), or Today once there's an entry.
  window.DABBLE.pages.Entries_today = function(){
    var page = document.getElementById("first-entry");
    if (!page) { return openingMonthAndYear(); }
    var form = document.getElementById("first-entry-form");
    var body = document.getElementById("first-entry-body");
    var save = form.querySelector("button[type=submit]");

    // The day it is where they are: a new account is still on the default time zone.
    var now = new Date();
    var pad = function(number) { return ("0" + number).slice(-2); };
    document.getElementById("first-entry-date").value =
      now.getFullYear() + "-" + pad(now.getMonth() + 1) + "-" + pad(now.getDate());
    document.getElementById("first-entry-day").textContent =
      now.toLocaleDateString("en-US", { weekday: "long", month: "long", day: "numeric" });

    // On a phone this would cover half the page with the keyboard.
    if (window.matchMedia("(pointer: fine)").matches) { body.focus({ preventScroll: true }); }

    // Starters go in at the end, so they never replace what's written.
    var starters = document.getElementById("first-entry-starters");
    starters.hidden = false;
    starters.addEventListener("click", function(event) {
      var button = event.target.closest("[data-starter]");
      if (!button) { return; }
      var written = body.value.replace(/\s+$/, "");
      body.value = (written ? written + "\n\n" : "") + button.getAttribute("data-starter") + " ";
      body.setCustomValidity("");
      body.focus();
      body.setSelectionRange(body.value.length, body.value.length);
    });

    body.addEventListener("input", function() { body.setCustomValidity(""); });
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
      if (event.persisted) { save.disabled = false; save.textContent = "Save my first entry"; }
    });

    // Back from replying to the email: show the entry it made, unless they've started writing here.
    document.addEventListener("visibilitychange", function() {
      if (document.hidden || !page.isConnected || body.value.trim()) { return; }
      fetch(window.location.href, { credentials: "same-origin" })
        .then(function(response) { return response.ok ? response.text() : null; })
        .then(function(html) {
          if (html && page.isConnected && html.indexOf('id="first-entry"') === -1 && !body.value.trim()) { window.location.reload(); }
        })
        .catch(function() {});
    });
  };
})();
