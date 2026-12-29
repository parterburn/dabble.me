// Pull down at the top of a page to load it again, in an iPhone's Home Screen app: iOS leaves that
// out there, along with Safari's reload button. Everywhere else the browser has its own. Only on pages that
// say so (refreshable_page?), which leaves out Write, Edit and Settings.
(function(){
  window.DABBLE = window.DABBLE || {};

  var FAR_ENOUGH = 64; // how far down the ring comes before letting go loads the page
  var FARTHEST = 88;
  var DRIFT = 6; // a tap can move this much
  var HOLD = 400; // longer than this before moving is a press, such as to select words

  // Something being written here would be lost. Search opens with the cursor in its box, which is fine
  // while the box is as it was.
  function unsaved(page) {
    return Array.from(page.querySelectorAll("textarea, input[type=search]")).some(function(field) { return field.value !== field.defaultValue; }) ||
      Boolean(document.activeElement && document.activeElement.matches("input:not([type=search]), textarea, select, [contenteditable]"));
  }

  // A menu or list that scrolls by itself, or a slider.
  function movesItself(target) {
    for (var node = target; node && node !== document.body; node = node.parentElement) {
      if (node.matches("input, textarea, select, dialog, [contenteditable]")) { return true; }
      if (node.scrollHeight > node.clientHeight && /auto|scroll/.test(getComputedStyle(node).overflowY)) { return true; }
    }
    return false;
  }

  DABBLE.pullToRefresh = function() {
    if (window.navigator.standalone !== true) { return; }

    var ring = document.createElement("div");
    ring.className = "s-pull-ring";
    ring.setAttribute("role", "status");
    var start = null; // where the finger went down, while this could still be a pull
    var pulling = false;
    var loading = false;
    var timer;

    var show = function(distance) {
      ring.style.setProperty("--pulled", distance + "px");
      ring.style.setProperty("--ring", Math.min(distance / FAR_ENOUGH, 1));
    };

    var putAway = function() {
      clearTimeout(timer);
      start = null;
      pulling = loading = false;
      ring.classList.remove("s-pull-ring--held", "s-pull-ring--loading");
      ring.textContent = "";
      show(0);
    };

    // Also for Write opening in place of this page (write_in_place.js): a slow page would land on top of it.
    var stop = DABBLE.stopRefresh = function() {
      if (loading) { window.stop(); }
      putAway();
    };

    var distance = function(touch) { return Math.max(0, Math.min((touch.clientY - start.y) / 2, FARTHEST)); };

    document.addEventListener("touchstart", function(event) {
      if (loading) { return; }
      if (pulling) { putAway(); } // a second finger
      start = null;

      var page = document.querySelector("main[data-refreshable]");
      if (!page || event.touches.length !== 1 || window.scrollY > 0 ) { return; }
      if (window.visualViewport && window.visualViewport.scale > 1.05) { return; }
      if (document.querySelector("dialog[open]") || movesItself(event.target) || unsaved(page)) { return; }

      start = { x: event.touches[0].clientX, y: event.touches[0].clientY, at: event.timeStamp };
    }, { passive: true });

    // Not passive: the page would bounce along under the ring.
    document.addEventListener("touchmove", function(event) {
      if (!start) { return; }

      var touch = event.touches[0];
      if (!pulling) {
        var down = touch.clientY - start.y;
        var across = Math.abs(touch.clientX - start.x);
        if (Math.max(Math.abs(down), across) < DRIFT) { return; }
        if (down <= across || event.timeStamp - start.at > HOLD || !window.getSelection().isCollapsed) {
          start = null;
          return;
        }
        pulling = true;
        if (!ring.isConnected) {
          document.body.append(ring);
          show(0);
        }
        ring.classList.add("s-pull-ring--held");
      }
      if (event.cancelable) { event.preventDefault(); }
      show(distance(touch));
    }, { passive: false });

    document.addEventListener("touchend", function(event) {
      if (!pulling) {
        start = null;
        return;
      }
      // Without a connection, loading would swap the page for an error with no way back.
      if (distance(event.changedTouches[0]) < FAR_ENOUGH || !navigator.onLine) {
        putAway();
        return;
      }

      start = null;
      pulling = false;
      loading = true;
      ring.classList.remove("s-pull-ring--held");
      ring.classList.add("s-pull-ring--loading");
      ring.innerHTML = "<span class=\"sr-only\">Refreshing</span>";
      show(FAR_ENOUGH);
      timer = setTimeout(stop, 10000); // the page never came
      window.location.reload();
    });

    document.addEventListener("touchcancel", function() { if (!loading) { putAway(); } });
    window.addEventListener("pageshow", putAway);
  };
}());
