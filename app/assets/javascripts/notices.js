// What a page says about what was just done (shared/_notice_pill, shared/_notice_card).
(function(){
  window.DABBLE = window.DABBLE || {};

  DABBLE.notices = function() {
    document.querySelectorAll(".s-notice-pill").forEach(function(pill) {
      // Screen readers say what changes in a status, not what the page came with.
      var text = pill.textContent;
      pill.textContent = "";
      requestAnimationFrame(function() { pill.textContent = text; });

      pill.addEventListener("click", function() { pill.remove(); });
      // Gone for good: hidden, it would show again when Write gives the page back (write_in_place.js).
      pill.addEventListener("animationend", function(event) {
        if (event.animationName === "notice-out") { pill.remove(); }
      });
    });

    document.addEventListener("click", function(event) {
      var close = event.target.closest(".s-notice-card__close");
      if (!close) { return; }

      var page = document.querySelector("main");
      close.closest(".s-notice-card").remove();
      // The keyboard goes on from the page, not from its very top.
      page.tabIndex = -1;
      page.style.outline = "none";
      page.focus({ preventScroll: true });
    });
  };
}());
