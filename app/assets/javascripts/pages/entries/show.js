(function(){
  // One entry (entries/show): the arrow keys, and swipes on a phone, go to the ones before and after.
  window.DABBLE.pages.Entries_random = window.DABBLE.pages.Entries_show = function(){
    var go = function(id) {
      var link = document.getElementById(id);
      if (link) { window.location = link.href; }
      return !!link;
    };

    document.addEventListener("keydown", function(event) {
      // Alt or Cmd with an arrow is the browser's Back and Forward.
      if (event.defaultPrevented || event.altKey || event.ctrlKey || event.metaKey || event.shiftKey) { return; }
      if (event.target.closest("input, select, textarea, dialog, [contenteditable]") || document.querySelector("dialog[open]")) { return; }
      var id = { ArrowLeft: "previous-entry", ArrowRight: "next-entry" }[event.key];
      if (id && go(id)) { event.preventDefault(); }
    });

    var options = { cssProps: { userSelect: true } };
    $(".j-swipe-date").hammer(options).on("swiperight", function() { go("previous-entry"); });
    $(".j-swipe-entry").hammer(options).on("swipeleft", function() { go("next-entry"); });
  };
}());
