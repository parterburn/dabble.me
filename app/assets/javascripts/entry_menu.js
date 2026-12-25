// The three dots on an entry (entries/_entry_menu). A click opens the menu, and so does a mouse
// over the dots. Escape, a click elsewhere, or tabbing away closes it.
(function() {
  var current, pinned, leaving;

  var button = function(menu) { return menu.querySelector("[aria-expanded]"); };
  var list = function(menu) { return menu.querySelector("ul"); };
  var menuAt = function(node) { return node && node.closest ? node.closest(".j-entry-menu") : null; };

  function close() {
    clearTimeout(leaving);
    if (!current) { return; }
    button(current).setAttribute("aria-expanded", "false");
    list(current).hidden = true;
    current = null;
  }

  function open(menu) {
    clearTimeout(leaving);
    if (menu === current) { return; }
    close();
    current = menu;
    button(menu).setAttribute("aria-expanded", "true");
    var items = list(menu);
    items.hidden = false;

    // Upward, when below would run off the window or under a phone's tabs.
    items.removeAttribute("data-up");
    var tabs = document.querySelector(".site-nav").getBoundingClientRect();
    var floor = tabs.top > window.innerHeight / 2 ? tabs.top : window.innerHeight;
    if (items.getBoundingClientRect().bottom > floor) { items.setAttribute("data-up", ""); }
  }

  document.addEventListener("click", function(event) {
    var menu = menuAt(event.target);
    if (!menu) { close(); return; }

    if (event.target.closest("[aria-expanded]")) {
      if (menu === current && pinned) { close(); return; }
      open(menu);
      pinned = true;
    } else if (event.target.closest("a, button")) {
      // Where focus goes back to after the dialog that Reflect opens.
      button(menu).focus({ preventScroll: true });
      close();
    }
  }, true); // before what the item itself does

  document.addEventListener("pointerover", function(event) {
    var menu = event.pointerType === "mouse" && menuAt(event.target);
    if (!menu) { return; }
    if (menu !== current) { pinned = false; }
    open(menu);
  });
  document.addEventListener("pointerout", function(event) {
    if (!current || pinned || menuAt(event.target) !== current || current.contains(event.relatedTarget)) { return; }
    clearTimeout(leaving);
    leaving = setTimeout(close, 250);
  });

  document.addEventListener("focusin", function(event) {
    if (current && !current.contains(event.target)) { close(); }
  });
  window.addEventListener("blur", close); // a tap on a song's player, which is a page of its own
  document.addEventListener("keydown", function(event) {
    if (event.key !== "Escape" || !current) { return; }
    if (current.contains(document.activeElement)) { button(current).focus(); }
    close();
  });
})();
