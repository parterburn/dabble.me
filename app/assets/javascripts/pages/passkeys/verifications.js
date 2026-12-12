(function(){
  // The admin passkey check (Passkeys::VerificationsController#new).
  // The passkey prompt opens by itself on page load; the button stays as the
  // way back in when the browser refuses an unprompted request (older Safari
  // wants a tap), the tab loaded in the background, or the prompt was dismissed.
  window.DABBLE.pages.Passkeys_Verifications_new = function(){
    var button = document.getElementById("verify-passkey");
    var error = document.getElementById("verify-passkey-error");
    if (!button) { return; }

    function showError(message) {
      error.textContent = message;
      error.classList.remove("hidden");
    }

    if (!DABBLE.webauthn.supported()) {
      button.disabled = true;
      showError("This browser can't use passkeys. Open Dabble Me in a browser that has your passkey.");
      return;
    }

    var attempt = 0;
    var pending = null;
    // The server keeps one challenge per session, so a new attempt waits for
    // the previous one to settle: an options request still loading can't be
    // aborted and would otherwise overwrite the new attempt's challenge.
    var previous = Promise.resolve();

    function start(manual) {
      if (pending) { pending.abort(); }
      var id = ++attempt;
      var controller = typeof AbortController === "function" ? new AbortController() : null;
      pending = controller;
      if (manual) { button.disabled = true; }
      error.classList.add("hidden");

      var run = previous.then(function() {
        if (id !== attempt) { return false; }
        return DABBLE.webauthn.verify({ signal: controller && controller.signal });
      });
      previous = run.catch(function() {});

      run
        .then(function(done) {
          if (id !== attempt) { return; }
          pending = null;
          if (!done) { button.disabled = false; }
        })
        .catch(function(err) {
          if (id !== attempt) { return; }
          pending = null;
          button.disabled = false;
          // A browser refusing the unprompted request isn't worth an error
          // (the button is right there), but a passkey the server refused is.
          if (manual || (err && err.errors)) {
            showError((err && err.errors && err.errors[0]) || "That passkey couldn't be confirmed. Try again.");
          }
        });
    }

    button.addEventListener("click", function() { start(true); });

    // Browsers refuse a passkey prompt for a tab that isn't in front, so wait
    // until it is. Only once per page load: a dismissed prompt stays dismissed.
    var autoStarted = false;
    function autoStart() {
      if (autoStarted || attempt > 0) { return; }
      if (document.visibilityState !== "visible" || !document.hasFocus()) { return; }
      autoStarted = true;
      window.removeEventListener("focus", autoStart);
      document.removeEventListener("visibilitychange", autoStart);
      start(false);
    }
    window.addEventListener("focus", autoStart);
    document.addEventListener("visibilitychange", autoStart);
    autoStart();
  };
})();
