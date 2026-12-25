(function(){
  // One entry (entries/show): the arrow keys, and swipes on a phone, go to the ones before and after.
  window.DABBLE.pages.Entries_random = window.DABBLE.pages.Entries_show = function(){
    var go = function(id) {
      var link = document.getElementById(id);
      if (link) { window.location = link.href; }
      return !!link;
    };

    document.addEventListener("keydown", function(event) {
      var id = { ArrowLeft: "previous-entry", ArrowRight: "next-entry" }[DABBLE.arrowKey(event)];
      if (id && go(id)) { event.preventDefault(); }
    });

    var options = { cssProps: { userSelect: true } };
    $(".j-swipe-date").hammer(options).on("swiperight", function() { go("previous-entry"); });
    $(".j-swipe-entry").hammer(options).on("swipeleft", function() { go("next-entry"); });
  };
}());
