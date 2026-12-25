(function(){
  window.DABBLE = window.DABBLE || {};

  // A <details> that's a menu: closed by Escape, or a click somewhere else.
  DABBLE.closingMenu = function(menu) {
    document.addEventListener("click", function(event) {
      if (!menu.contains(event.target)) { menu.open = false; }
    });
    menu.addEventListener("keydown", function(event) {
      if (event.key !== "Escape" || !menu.open) { return; }
      menu.open = false;
      menu.querySelector("summary").focus();
    });
  };
}());
