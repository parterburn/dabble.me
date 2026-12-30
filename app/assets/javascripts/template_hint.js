// The row on Write that says there are templates, for someone with none (entries/_template_hint). Its ×
// puts it away for good, then calls dismissed(), with whether it had the cursor. Returns a function
// that shows or hides it, and takes the day being written about, for the way back from Templates.
(function() {
  window.DABBLE = window.DABBLE || {};

  DABBLE.templateHint = function(dismissed) {
    var hint = document.getElementById("template-hint");
    if (!hint) { return function() {}; }

    var row = hint.closest("[hidden]"); // each page has it hidden to start with
    var link = hint.querySelector("a");
    var gone = false;
    // A tap leaves the cursor in the text, and a phone's keyboard up.
    hint.addEventListener("mousedown", function(event) { event.preventDefault(); });
    hint.querySelector("button").addEventListener("click", function() {
      var hadCursor = hint.contains(document.activeElement);
      var token = document.querySelector("meta[name='csrf-token']");
      gone = true;
      row.hidden = true;
      dismissed(hadCursor);
      // If this doesn't get through, the row is back next time.
      fetch(hint.dataset.dismissUrl, { method: "DELETE", keepalive: true, headers: { "X-CSRF-Token": token ? token.content : "" } })
        .catch(function() {});
    });

    return function(offered, day) {
      row.hidden = gone || !offered;
      if (!day) { return; }

      var address = new URL(link.href);
      address.searchParams.set("write_day", day);
      link.href = address.href;
    };
  };
})();
