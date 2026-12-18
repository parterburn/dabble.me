(function() {
  // Confirmation popup + fresh passkey prompt for deleting a user from
  // /admin/users/:id/edit. Bound on DOMContentLoaded so it still works when
  // edit_user is re-rendered after a failed update_user or ignored-image save.
  function setup() {
    var openButton = document.getElementById("admin-delete-user-open");
    var dialog = document.getElementById("admin-delete-user-dialog");
    var confirmButton = document.getElementById("admin-delete-user-confirm");
    var errorBox = document.getElementById("admin-delete-user-error");
    if (!openButton || !dialog || !confirmButton || !errorBox) { return; }

    var optionsUrl = dialog.getAttribute("data-options-url");
    var deleteUrl = dialog.getAttribute("data-delete-url");
    var defaultLabel = confirmButton.textContent;
    var pending = null;
    var busy = false;

    function showError(message) {
      errorBox.textContent = message;
      errorBox.classList.remove("hidden");
    }

    function clearError() {
      errorBox.textContent = "";
      errorBox.classList.add("hidden");
    }

    function setBusy(state) {
      busy = state;
      confirmButton.disabled = state || !DABBLE.webauthn.supported();
      confirmButton.textContent = state ? "Waiting for passkey\u2026" : defaultLabel;
    }

    openButton.addEventListener("click", function() {
      clearError();
      setBusy(false);
      if (!DABBLE.webauthn.supported()) {
        showError("This browser can't use passkeys. Open Dabble Me in a browser that has your passkey.");
      }
      dialog.showModal();
    });

    dialog.addEventListener("click", function(e) {
      if (busy) { return; }
      if (e.target === dialog || e.target.closest("[data-close-dialog]")) {
        dialog.close();
      }
    });

    dialog.addEventListener("close", function() {
      if (pending) {
        pending.abort();
        pending = null;
      }
    });

    confirmButton.addEventListener("click", function() {
      if (busy || !DABBLE.webauthn.supported()) { return; }
      clearError();
      setBusy(true);

      var controller = typeof AbortController === "function" ? new AbortController() : null;
      pending = controller;

      DABBLE.webauthn.confirmAction(optionsUrl, deleteUrl, {
        method: "DELETE",
        signal: controller && controller.signal
      })
        .then(function(response) {
          pending = null;
          if (!response) {
            setBusy(false);
            return;
          }
          window.location.href = response.redirect_url;
        })
        .catch(function(err) {
          pending = null;
          setBusy(false);
          var message = (err && err.errors && err.errors[0]) || "That passkey couldn't be confirmed. Try again.";
          showError(message);
        });
    });
  }

  if (document.readyState === "loading") {
    document.addEventListener("DOMContentLoaded", setup);
  } else {
    setup();
  }
})();
