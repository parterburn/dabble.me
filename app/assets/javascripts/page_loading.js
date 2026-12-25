(function(){
  window.DABBLE = window.DABBLE || {};

  var timer;

  function clear() {
    clearTimeout(timer);
    document.documentElement.removeAttribute("data-loading");
    document.querySelectorAll("[data-opening], [data-leaving]").forEach(function(tapped) {
      tapped.removeAttribute("data-opening");
      tapped.removeAttribute("data-leaving");
    });
  }

  function show(tapped) {
    clear();
    tapped.setAttribute("data-opening", "");
    var tabs = tapped.closest("nav");
    if (tabs) {
      tabs.querySelectorAll("[aria-current]").forEach(function(tab) {
        if (tab !== tapped) { tab.setAttribute("data-leaving", ""); }
      });
    }
    document.documentElement.setAttribute("data-loading", "");
    timer = setTimeout(clear, 10000); // the page never came
  }

  DABBLE.showLoading = show;
  DABBLE.doneLoading = clear;

  // Goes to a page from a tap on something that isn't a link.
  DABBLE.openPage = function(url, tapped) {
    show(tapped);
    window.location.href = url;
  };

  // A tap on a link shows at once, while its page is on the way: a line runs along the navigation,
  // and a tab looks chosen already (navbar.scss). Not for a link with data-file: that's a
  // download, so this page stays.
  DABBLE.pageLoading = function() {
    // On the window, to come after any handler that keeps the click on this page.
    window.addEventListener("click", function(event) {
      var link = event.target.closest && event.target.closest("a[href]");
      if (!link || event.defaultPrevented || event.metaKey || event.ctrlKey || event.shiftKey || event.altKey) { return; }
      if (link.origin !== window.location.origin || link.isContentEditable || link.dataset.method) { return; }
      if (link.hasAttribute("download") || link.hasAttribute("data-file")) { return; }
      if (link.target && link.target !== "_self") { return; }
      if (link.hash && link.pathname === window.location.pathname && link.search === window.location.search) { return; }
      show(link);
    });

    // Back shows this page again as it was left.
    window.addEventListener("pageshow", clear);
  };
}());
