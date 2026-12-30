(function(){
    window.DABBLE.pages.Registrations_delete_account = window.DABBLE.pages.Registrations_security = window.DABBLE.pages.Registrations_settings = window.DABBLE.pages.Registrations_edit = window.DABBLE.pages.Registrations_update = function(){

    // The password, or the emailed code on an account with no password.
    var $proof = $('#user_current_password').length ? $('#user_current_password') : $('#user_email_code');
    var proofNeeded = $('#user_current_password').length
      ? { title: "Password Needed", text: "Enter your current password." }
      : { title: "Code Needed", text: "Tap Email me a code, then enter the code from the email." };

    $(".j-edit-security").on({
      click: function(e){
        if ($proof.length > 0 && $proof.val().length === 0) {
          swal({title: proofNeeded.title, text: proofNeeded.text, type: "error", confirmButtonText: "Ok"});
          return false;
        }
      }
    });

    $(".j-delete-user").on({
      click: function(e){
        var hasPassword = ($('#user_current_password').val() || '').length > 0;
        var hasCode = ($('#user_email_code').val() || '').length > 0;
        var hasPasskey = ($('#user_passkey_assertion').val() || '').length > 0;
        if ($proof.length > 0 && !hasPassword && !hasCode && !hasPasskey) {
          swal({title: proofNeeded.title, text: proofNeeded.text, type: "error", confirmButtonText: "Ok"});
          return false;
        }
      }
    });

    var deletePasskeyButton = document.getElementById("delete-with-passkey");
    if (deletePasskeyButton && DABBLE.webauthn && DABBLE.webauthn.supported()) {
      deletePasskeyButton.classList.remove("hidden");
      var deletePasskeyError = document.getElementById("delete-passkey-error");

      deletePasskeyButton.addEventListener("click", function() {
        var form = deletePasskeyButton.form;
        var ack = document.getElementById("account_deletion_ack");
        if (ack && !ack.checked) {
          ack.reportValidity();
          return;
        }

        if (!window.confirm(deletePasskeyButton.getAttribute("data-confirm-message"))) {
          return;
        }

        deletePasskeyButton.disabled = true;
        if (deletePasskeyError) { deletePasskeyError.classList.add("hidden"); }

        DABBLE.webauthn.assert({ purpose: "delete_account" })
          .then(function(assertion) {
            if (!assertion) {
              deletePasskeyButton.disabled = false;
              return;
            }
            document.getElementById("user_passkey_assertion").value = JSON.stringify(assertion);
            $(form).find('input[type=submit]').prop('disabled', true).addClass('disabled');
            form.submit();
          })
          .catch(function(err) {
            deletePasskeyButton.disabled = false;
            if (deletePasskeyError) {
              deletePasskeyError.textContent = (err && err.errors && err.errors[0]) || "That passkey couldn't be confirmed. Try again.";
              deletePasskeyError.classList.remove("hidden");
            }
          });
      });
    }

    var tomorrow = new Date();
    tomorrow.setDate(tomorrow.getDate() + 1);
    $.extend($.fn.pickadate.defaults, {
      format: 'mmmm d, yyyy',
      selectYears: true,
      selectMonths: true,
      max: tomorrow,
      selectYears: 20
    });

    $('.pickadate').pickadate();

    // When the plan renews, which can take Stripe a moment. Without it, the card stays as it is.
    var billing = document.querySelector("[data-plan-path]");
    if (billing) {
      fetch(billing.dataset.planPath, { credentials: "same-origin", signal: AbortSignal.timeout(8000) })
        .then(function(response) { return response.ok && !response.redirected ? response.text() : null; })
        .then(function(html) { if (html) { billing.innerHTML = html; } })
        .catch(function() {});
    }

    // The parts of the page, in the list down the side.
    var parts = document.querySelector(".j-settings-parts");
    if (parts) { DABBLE.followPage(parts.closest("nav"), Array.from(parts.querySelectorAll("a"))); }
    
    $("#add-passkey").on("click", function(e) {
      e.preventDefault();

      // Not needed just after signing in with an emailed code (data-proof-needed="false").
      if ($(this).data("proof-needed") !== false && $proof.length > 0 && $proof.val().length === 0) {
        swal({title: proofNeeded.title, text: proofNeeded.text + " Then tap Add Passkey.", type: "error", confirmButtonText: "Ok"});
        $proof.focus();
        return false;
      }

      var nickname = prompt("Enter a nickname for this passkey (e.g. MacBook Air, YubiKey):", "Passkey");
      if (nickname) {
        DABBLE.webauthn.register(nickname, $('#user_current_password').val(), $('#user_email_code').val());
      }
    });

    $('form').submit(function(){
      $(this).find('input[type=submit]').prop('disabled', true);
      $(this).find('input[type=submit]').addClass('disabled');
    });

  };
}());
