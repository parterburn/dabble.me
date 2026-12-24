(function(){
  // What a draft keeps from the formatted editor, on the new and edit pages (drafts.js).
  function keepDraft(form) {
    var isNew = form.dataset.draft === "new";
    var $text = $("#entry_entry");
    var date = form.querySelector(".pickadate");
    var prompt = form.querySelector(".s-inspiration"); // its words, and which one it is
    var photos = form.querySelector("input[type=file]");
    var show = function(page) {
      $text.summernote("code", page.text);
      if (page.date !== date.value) { $(date).pickadate("picker").set("select", page.date, { format: "mmmm d, yyyy" }); }
      if (prompt && page.prompt) { prompt.innerHTML = page.prompt; }
    };
    var opened = { text: $text.summernote("code"), date: date.value, prompt: prompt && prompt.innerHTML };

    var changed = DABBLE.drafts.keep(form, {
      read: function() {
        var text = $text.summernote("code");
        if (isNew ? $text.summernote("isEmpty") || text === opened.text : text === opened.text && date.value === opened.date) { return null; }
        return { text: text, date: date.value, prompt: prompt && prompt.innerHTML, photos: photos.files.length > 0, openedText: opened.text };
      },
      // A new entry's comes back to Write, or to its own day. An edit's comes back unless the entry
      // has changed since.
      accepts: function(draft) {
        if (isNew) { return form.dataset.dayChosen !== "true" || draft.date === opened.date; }
        return draft.openedText === opened.text;
      },
      write: show,
      reset: function() { show(opened); }
    });
    $text.on("summernote.change", changed);
  }

  window.DABBLE.pages.Entries_new = window.DABBLE.pages.Entries_create = function(){
    // Write on a Free account (entries/new_today) is a page of its own.
    if (document.getElementById("today-entry")) { return DABBLE.todayEntry(); }

    DABBLE.photoPickers();

    $('form').submit(function(){
      $(this).find('input[type=submit]').prop('disabled', true);
      $(this).find('input[type=submit]').addClass('disabled');
    });

    var tomorrow = new Date();
    tomorrow.setDate(tomorrow.getDate() + 1);
    $.extend($.fn.pickadate.defaults, {
      format: 'mmmm d, yyyy',
      selectYears: true,
      selectMonths: true,
      max: tomorrow
    });

    $('.pickadate').pickadate();  

    keepDraft(document.getElementById("entry_entry").form);

    Offline.on("down", function () {
        $("form input[type=submit]").attr("disabled", "disabled").addClass("disabled");
    });

    Offline.on("up", function () {
        $("form input[type=submit]").removeAttr("disabled").removeClass("disabled");
    });    

  };

}());
