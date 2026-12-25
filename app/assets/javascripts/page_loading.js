(function(){
  window.DABBLE = window.DABBLE || {};

  // A tap on a link shows at once, while its page is on the way: a line runs along the navigation,
  // and a tab looks chosen already (navbar.scss).
  DABBLE.pageLoading = function() {
    var timer;

    function clear() {
      clearTimeout(timer);
      document.documentElement.removeAttribute("data-loading");
      document.querySelectorAll("[data-opening], [data-leaving]").forEach(function(link) {
        link.removeAttribute("data-opening");
        link.removeAttribute("data-leaving");
      });
    }

    // On the window, to come after any handler that keeps the click on this page.
    window.addEventListener("click", function(event) {
      var link = event.target.closest("a[href]");
      if (!link || event.defaultPrevented || event.metaKey || event.ctrlKey || event.shiftKey || event.altKey) { return; }
      if (link.origin !== window.location.origin || link.hasAttribute("download") || link.dataset.method) { return; }
      if (link.target && link.target !== "_self") { return; }
      if (link.hash && link.pathname === window.location.pathname && link.search === window.location.search) { return; }

      clear();
      link.setAttribute("data-opening", "");
      var tabs = link.closest("nav ul");
      var tab = tabs && tabs.querySelector("[aria-current]");
      if (tab && tab !== link) { tab.setAttribute("data-leaving", ""); }
      document.documentElement.setAttribute("data-loading", "");
      timer = setTimeout(clear, 10000); // it was a file, or the page never came
    });

    // Back shows this page again as it was left.
    window.addEventListener("pageshow", clear);
  };
}());
