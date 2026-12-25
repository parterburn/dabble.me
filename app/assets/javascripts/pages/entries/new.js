(function(){
  // The writing prompt over a new entry: a tap puts it in the entry in bold, on a line of its own
  // where the writer is, with the cursor under it for the answer, as in the iPhone app.
  function insertPrompt($text, question) {
    var editable = $text.data("summernote").layoutInfo.editable[0];
    // Where the writer last was, or the end if they haven't been in the text, or a draft or template
    // has replaced it since. Read first: what follows focuses the editor, which moves it to the start.
    var place = $text.summernote("getLastRange");

    if ($text.summernote("codeview.isActivated")) { $text.summernote("codeview.deactivate"); }
    $text.data("summernote").modules.editor.history.recordUndo(); // so undo takes away only the prompt
    $text.summernote("beforeCommand");
    if (place.sc === editable || !editable.contains(place.sc)) { place = $.summernote.range.createFromBodyElement(editable); }

    // A line gets a paragraph if it has none, as the first one typed doesn't.
    var line = place.wrapBodyInlineWithPara().sc;
    if (line === editable) { line = editable.lastChild; }
    while (line.parentNode !== editable) { line = line.parentNode; }

    var answer = $("<p><br></p>")[0];
    line.after($("<p>").append($("<b>").text(question))[0], answer);
    if (/^(<br>|&nbsp;|\s)*$/.test(line.innerHTML)) { line.remove(); }
    $text.summernote("setLastRange", $.summernote.range.create(answer, 0).select());
    $text.summernote("afterCommand");
  }

  // What a draft keeps from the formatted editor, on the new and edit pages (drafts.js).
  function keepDraft(form) {
    var isNew = form.dataset.draft === "new";
    var $text = $("#entry_entry");
    var $date = $(form).find(".pickadate");
    var picker = $date.pickadate("picker");
    var question = document.getElementById("entry-prompt"); // on a new entry
    var photos = form.querySelector("input[type=file]");

    var day = function() { return picker.get("select", "yyyy-mm-dd"); };
    var show = function(html, date) {
      $text.summernote("code", html);
      if (date && date !== day()) { picker.set("select", date, { format: "yyyy-mm-dd" }); }
    };
    var outdated = function(draft) { return draft.version !== form.dataset.draftVersion; };
    var opened = { text: $text.summernote("code"), date: day() };

    var changed = DABBLE.drafts.keep(form, {
      read: function() {
        var text = $text.summernote("code");
        // After a save that failed, the page opens with words that aren't saved yet (draftUnsaved).
        var untouched = isNew ? $text.summernote("isEmpty") : !form.dataset.draftUnsaved && text === opened.text && day() === opened.date;
        if (untouched) { return null; }

        // An edit keeps its day only when the writer moved it, so it can't undo a move made elsewhere.
        var date = isNew || form.dataset.draftUnsaved || day() !== opened.date ? day() : null;
        return { text: text, html: true, date: date, photos: photos.files.length > 0, version: form.dataset.draftVersion };
      },
      // A new entry's comes back to Write, or to its own day. An edit's always does, unless the
      // entry already says the same.
      accepts: function(draft) {
        if (isNew) { return form.dataset.dayChosen !== "true" || draft.date === opened.date; }
        return !outdated(draft) || DABBLE.drafts.toText(draft) !== DABBLE.drafts.toText({ text: opened.text, html: true });
      },
      write: function(draft) {
        // Both are kept when the entry has new words too, from an emailed reply or the phone.
        var both = !isNew && outdated(draft);
        show((both ? opened.text + "<hr>" : "") + DABBLE.drafts.toHtml(draft), draft.date);
        form.querySelector(".j-draft-outdated").hidden = !both;
      },
      reset: function() {
        show(opened.text, opened.date);
        if (question) { question.hidden = false; }
      }
    });
    if (question) {
      question.addEventListener("click", function() {
        insertPrompt($text, question.querySelector(".j-question").textContent);
        question.hidden = true;
      });
    }
    $text.on("summernote.change", changed);
    $date.on("change", changed); // the date picker's own event, which the form doesn't hear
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
