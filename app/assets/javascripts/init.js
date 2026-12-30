(function(){
  window.DABBLE = window.DABBLE || {};

  DABBLE.pages = DABBLE.pages || {};

  DABBLE.init = function(){
    DABBLE.drafts.clearSent();

    var didScroll = false;
    var lastScrollTop = 0;
    var delta = 20;

    // Back to top shows on the way up a long page, on computers.
    $(window).scroll(function() {
      didScroll = true;
    });

    setInterval(function() {
      if (!didScroll) return;
      didScroll = false;

      var top = $(window).scrollTop();
      if (Math.abs(lastScrollTop - top) <= delta) return;

      if (top > lastScrollTop) {
        $(".j-back-to-top").fadeOut();
      } else if (window.innerHeight + top >= 1600 && $(window).width() > 768) {
        $(".j-back-to-top").fadeIn();
      }
      lastScrollTop = top;
    }, 250);

    UI.tooltips("[rel='tooltip-mobile-friendly']");

    if ($(window).width() > 768) {
      // First-week hint about when emails arrive. It points at Settings, and
      // goes away once the mouse or the Tab key gets there.
      var $settingsHint = $("[rel='popover_settings']");
      UI.popover($settingsHint);
      $settingsHint.on('mouseenter focusin', function() { UI.hidePopover($settingsHint); });

      UI.tooltips("[rel='tooltip']");
    }

    DABBLE.shortcuts.listen();
    DABBLE.pageLoading();
    DABBLE.tabBar();
    DABBLE.notices();
    DABBLE.pullToRefresh();
    DABBLE.writeInPlace();
    DABBLE.entryPreviews();
    DABBLE.uploadingPhotos();

    // The year or month chosen from a long list down the side stays in view there.
    $(".s-side-nav [aria-current]").last().each(function() { DABBLE.showRow(this.closest(".s-side-nav"), this); });

    $(".pictureFrame img").unveil(300);

    $(document).on('click', '.j-copy-to-clipboard', function(e) {
      e.preventDefault();
      var $btn = $(this);
      var content = $btn.data('content');

      // An icon inside a field: it turns into a check, and the words go beside the field's label.
      var $field = $btn.closest('.j-copy-field');
      if ($field.length) {
        var $icon = $btn.find('.slab-icon');
        var $status = $field.find('[role=status]');
        var copied = function(worked) {
          clearTimeout($btn.data('timer'));
          $icon.toggleClass('slab-icon--check', worked).toggleClass('slab-icon--copy', !worked);
          $status.text(worked ? 'Copied' : "Couldn't copy");
          $btn.data('timer', setTimeout(function() {
            $icon.removeClass('slab-icon--check').addClass('slab-icon--copy');
            $status.text('');
          }, 2000));
        };
        // No clipboard at all throws, so it's asked for inside a promise.
        Promise.resolve().then(function() { return navigator.clipboard.writeText(content); })
          .then(function() { copied(true); }, function() { copied(false); });
        return;
      }

      navigator.clipboard.writeText(content).then(function() {
        var originalHtml = $btn.html();
        $btn.html('<span class="slab-icon slab-icon--clipboard" aria-hidden="true"></span> Copied!');
        setTimeout(function() {
          $btn.html(originalHtml);
        }, 2000);
      });
    });

  };

})();
