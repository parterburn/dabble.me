// Keeps the tabs at the bottom of an iPhone's screen. iOS 26 and 27 can go on measuring the page as if
// the keyboard were up after it has closed (developer.apple.com/forums/thread/800125). What's fixed to
// the bottom then hangs in the middle of the screen, as far up as the view says it has moved
// (offsetTop), so navbar.scss moves it that far down.
(function(){
  window.DABBLE = window.DABBLE || {};

  DABBLE.tabBar = function() {
    var view = window.visualViewport;
    if (!view) { return; }

    var root = document.documentElement;
    var settle = function() {
      var keyboard = view.scale < 1.05 && window.innerHeight - view.height > 100;
      var writing = document.activeElement && document.activeElement.matches("input, textarea, select, [contenteditable]");
      var astray = keyboard && !writing;
      root.classList.toggle("has-stray-tabs", astray);
      root.style.setProperty("--stray", astray ? view.offsetTop + "px" : "");
    };

    view.addEventListener("resize", settle);
    view.addEventListener("scroll", settle);
    document.addEventListener("focusin", settle);
    document.addEventListener("focusout", function() { setTimeout(settle, 0); }); // once it has left
    window.addEventListener("pageshow", settle);
  };
}());
