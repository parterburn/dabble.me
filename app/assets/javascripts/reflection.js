// "Reflect on this entry" (the sparkles button on an entry). Opens a native
// <dialog>. The first time, it explains the feature and waits for "Agree &
// Generate Reflection"; the account remembers that (EntriesController#reflection),
// so later ones start right away. The reflection itself isn't saved.
// "Answer in Entry" opens the entry in the editor with the reflection's question at its end.
// Plain JS on purpose: no new code on jQuery.
(function() {
  window.DABBLE = window.DABBLE || {};

  var opener, dialog, body, support, dateLine, note, answer, pending, url;
  var agreed = false; // on this page; the button's data-agreed is the account's answer
  var written = {}; // reflections (and any crisis line) by url, so reopening one doesn't ask for another; gone with the page

  // The question on its way to the editor (pages/entries/new.js), in this tab only, and gone once
  // that opens. Not in the address: it can say what's in the entry, and addresses are logged.
  var QUESTION = 'reflection-question';

  function sendQuestion() {
    var link = answer.querySelector('a');
    try {
      sessionStorage.setItem(QUESTION, JSON.stringify({ day: link.dataset.day, question: link.dataset.question }));
    } catch (e) { /* storage is turned off: the entry opens without it */ }
  }

  DABBLE.reflectionQuestion = function(day) {
    try {
      var sent = JSON.parse(sessionStorage.getItem(QUESTION));
      sessionStorage.removeItem(QUESTION);
      return sent && sent.day === day ? sent.question : null;
    } catch (e) { return null; }
  };

  function build() {
    dialog = document.createElement('dialog');
    dialog.className = 's-reflection-dialog';
    dialog.setAttribute('aria-labelledby', 'reflection-title');
    dialog.innerHTML =
      '<div class="s-reflection-header">' +
        '<h4 id="reflection-title">Reflection</h4>' +
        '<button type="button" class="close" aria-label="Close"><span aria-hidden="true">&times;</span></button>' +
      '</div>' +
      '<div class="s-reflection-content">' +
        '<p class="s-reflection-date"></p>' +
        '<div class="s-reflection-support" aria-live="polite"></div>' +
        '<div class="s-reflection-body" aria-live="polite"></div>' +
        '<p class="s-reflection-answer" hidden><a class="btn btn-primary"><span class="slab-icon slab-icon--edit" aria-hidden="true"></span> Answer in Entry</a></p>' +
        '<p class="s-reflection-note"><span class="slab-icon slab-icon--lock" aria-hidden="true"></span> Written by AI from this entry. It isn\'t saved, and your entries aren\'t used to train AI models.</p>' +
      '</div>';
    document.body.appendChild(dialog);

    body = dialog.querySelector('.s-reflection-body');
    support = dialog.querySelector('.s-reflection-support');
    dateLine = dialog.querySelector('.s-reflection-date');
    note = dialog.querySelector('.s-reflection-note');
    answer = dialog.querySelector('.s-reflection-answer');
    dialog.querySelector('.close').addEventListener('click', function() { dialog.close(); });
    // A click on the backdrop lands on the dialog element itself.
    dialog.addEventListener('click', function(e) {
      if (e.target === dialog) dialog.close();
      else if (e.target.closest('.j-generate-reflection')) {
        agreed = true;
        generate();
      } else if (e.target.closest('.s-reflection-answer a')) {
        if (e.metaKey || e.ctrlKey || e.shiftKey || e.altKey) return; // another tab wouldn't get the question
        sendQuestion();
        // Closed before write_in_place.js hears the tap: nothing outside an open dialog takes the cursor.
        dialog.close();
      }
    });
    dialog.addEventListener('close', function() { if (pending) pending.abort(); });
  }

  // What the feature does and where the entry goes, before anything is sent.
  // Matches the AI section of the privacy policy.
  function showIntro() {
    support.innerHTML = '';
    answer.hidden = note.hidden = true;
    body.innerHTML =
      '<div class="s-reflection-intro">' +
        '<p>Get a short reflection on this entry: a note on how it feels, an observation or two, and one question to think about.</p>' +
        '<p>To write it, Dabble Me sends this entry to Anthropic, the maker of Claude, with its photo if it has one and short excerpts of a few related entries for context. ' +
        'The reflection is shown here and not saved, and Anthropic doesn\'t use your entries to train its models.</p>' +
        '<button type="button" class="btn btn-primary j-generate-reflection" autofocus>' +
          '<span class="slab-icon slab-icon--sparkles" aria-hidden="true"></span> Agree &amp; Generate Reflection' +
        '</button>' +
      '</div>';
  }

  function showError(message) {
    var p = document.createElement('p');
    p.className = 'text-danger';
    p.textContent = message || 'Something went wrong. Try again in a minute.';
    body.replaceChildren(p);
  }

  // Claude puts its one question in bold, at the end (Entry::AiAssistant). None is offered beside a
  // crisis line, or without PRO, which editing needs.
  function show(data) {
    body.innerHTML = data.html;
    support.innerHTML = data.support || '';
    var bold = body.querySelectorAll('strong, b');
    var question = bold.length ? bold[bold.length - 1].textContent.trim() : '';
    answer.hidden = !question || Boolean(data.support) || !opener.dataset.editor;
    if (answer.hidden) return;

    var link = answer.querySelector('a');
    link.href = opener.dataset.editor;
    link.dataset.day = opener.dataset.day;
    link.dataset.question = question;
  }

  // Where the writer is now, for the right country's crisis line if the entry suggests one.
  function timeZone() {
    try { return Intl.DateTimeFormat().resolvedOptions().timeZone || ''; } catch (e) { return ''; }
  }

  function generate() {
    note.hidden = false;
    answer.hidden = true;
    support.innerHTML = '';
    if (written[url]) return show(written[url]);

    var asked = url;
    body.innerHTML = '<p class="s-reflection-loading"><span class="slab-icon slab-icon--spinner slab-icon--spin" aria-hidden="true"></span> Reflecting&hellip;</p>';

    var request = pending = new AbortController();
    var token = document.querySelector('meta[name="csrf-token"]');
    fetch(url, {
      method: 'POST',
      credentials: 'same-origin',
      body: new URLSearchParams({ agreed: 'true', time_zone: timeZone() }),
      headers: { 'Accept': 'application/json', 'X-CSRF-Token': token ? token.content : '' },
      signal: request.signal
    }).then(function(response) {
      return response.json().catch(function() { return {}; }).then(function(data) {
        // The server sanitizes this HTML (EntriesController#reflection).
        // A crisis line, when the entry suggests one: with a reflection or without.
        if (response.ok && data.html) {
          written[asked] = data;
          show(data);
        } else {
          support.innerHTML = data.support || '';
          showError(data.error);
        }
      });
    }).catch(function(error) {
      if (error.name !== 'AbortError') showError();
    }).then(function() {
      if (pending === request) pending = null;
    });
  }

  document.addEventListener('click', function(e) {
    var link = e.target.closest('.j-reflect');
    if (!link) return;
    e.preventDefault();
    if (!dialog) build();

    opener = link;
    url = link.dataset.url;
    dateLine.textContent = link.dataset.date;
    if (agreed || link.dataset.agreed === 'true') generate();
    else showIntro();
    dialog.showModal();
  });
})();
