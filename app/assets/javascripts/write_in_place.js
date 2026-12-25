// Opens Write with an iPhone's keyboard up. Safari shows the keyboard only for a field that takes the
// cursor during a tap, or takes it over from another field, and never on a page that just loaded. So
// a tap on a link to Write puts the cursor in a stand-in field at once, loads Write in place of this
// page, and hands the cursor to the entry. Back and Cancel put this page back as it was. If anything
// goes wrong, the link is followed as usual.
(function(){
  window.DABBLE = window.DABBLE || {};

  var WRITE = "/entries/new";
  var EDITORS = "#entry-editor, #today-entry"; // PRO's, and a Free account's
  var before = null; // the page Write took the place of
  var opening = false;

  DABBLE.writesInPlace = function() { return Boolean(before); };

  // Whether a new entry's page takes the cursor as it opens. On other phones Chrome (since 142) lets a
  // page do that when a tap opened it. Where it can't, the first tap brings up the keyboard.
  DABBLE.opensWriting = function() {
    var tapped = navigator.userActivation && navigator.userActivation.hasBeenActive;
    return Boolean(before || tapped) || window.matchMedia("(pointer: fine)").matches;
  };

  function standIn() {
    var field = document.createElement("textarea");
    field.setAttribute("aria-label", "Entry");
    // Smaller letters than 16px would have an iPhone zoom in on it.
    field.style.cssText = "position: fixed; inset: 0 0 auto; height: 44px; opacity: 0; font-size: 16px; pointer-events: none;";
    document.body.append(field);
    field.focus({ preventScroll: true });
    return field;
  }

  // The same scripts and styles as this page's: not when there's been a deploy since.
  function matches(page) {
    return ["script[src*='/application']", "link[href*='/app-tailwind.css']"].every(function(asset) {
      var here = document.querySelector(asset);
      var there = page.querySelector(asset);
      return here && there && here.outerHTML === there.outerHTML;
    });
  }

  function open(page, link, field) {
    before = { nodes: document.createDocumentFragment(), title: document.title, action: window.action,
               look: document.body.className, place: window.scrollY, link: link };
    Array.from(document.body.childNodes).forEach(function(node) { if (node !== field) { before.nodes.append(node); } });
    document.body.prepend.apply(document.body, Array.from(page.body.childNodes));
    document.body.className = page.body.className;
    document.title = page.title;
    window.action = "Entries_new";
    history.pushState({ writing: true }, "", link.href);
    window.scrollTo(0, 0);

    DABBLE.pages.Entries_new();
    // What they typed while it loaded.
    if (field.value) { document.execCommand("insertText", false, field.value); }
  }

  function putBack() {
    var page = before;
    before = null;
    document.body.replaceChildren(page.nodes);
    document.body.className = page.look;
    document.title = page.title;
    window.action = page.action;
    window.scrollTo(0, page.place);
    page.link.focus({ preventScroll: true });
  }

  DABBLE.writeInPlace = function() {
    // Only there: Safari on a phone or tablet.
    if (!window.GestureEvent || !window.matchMedia("(pointer: coarse)").matches) { return; }

    document.addEventListener("click", function(event) {
      var link = event.target.closest("a[href]");
      if (!link || event.defaultPrevented || event.metaKey || event.ctrlKey || event.shiftKey || event.altKey) { return; }
      if (link.origin !== location.origin || link.pathname !== WRITE || location.pathname === WRITE) { return; }

      event.preventDefault();
      if (opening) { return; }
      opening = true;
      var field = standIn();
      DABBLE.showLoading(link);
      Promise.resolve().then(function() { return fetch(link.href, { signal: AbortSignal.timeout(8000) }); })
        .then(function(response) { return response.text(); })
        .then(function(html) {
          var page = new DOMParser().parseFromString(html, "text/html");
          if (!page.querySelector(EDITORS) || !matches(page)) { throw new Error("Not Write, or not this version"); }

          DABBLE.doneLoading();
          open(page, link, field);
        })
        .catch(function() { location.href = link.href; })
        .finally(function() {
          opening = false;
          field.remove();
        });
    });

    window.addEventListener("popstate", function(event) {
      if (before && location.pathname !== WRITE) { return putBack(); }
      if (!before && event.state && event.state.writing) { location.reload(); } // Forward again
    });
  };
}());
