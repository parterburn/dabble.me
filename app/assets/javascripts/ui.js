// The interactive pieces the app took from Bootstrap 3's JavaScript: tooltips,
// and the first-week settings hint (a popover). Markup and class names are
// unchanged.
(function ($) {
  "use strict";

  var UI = window.UI = {};

  // Place a tip above ("top") or below ("bottom") an element, centered on it.
  // This follows Bootstrap's tooltip.js step by step so tips land exactly
  // where they used to: near the right edge a tip narrows to fit rather than
  // shifting, and its arrow moves to keep pointing at the element.
  function place($tip, $el, placement) {
    $tip.css({ top: 0, left: 0, display: "block" }).addClass(placement).appendTo(document.body);
    // Under an element at the top of the window, where there's no room above it.
    if (placement === "top" && $el[0].getBoundingClientRect().top < $tip[0].offsetHeight) {
      $tip.removeClass("top").addClass("bottom");
      placement = "bottom";
    }
    var rect = $el[0].getBoundingClientRect();
    var pos = { top: rect.top + window.scrollY, left: rect.left + window.scrollX, width: rect.width, height: rect.height };
    var width = $tip[0].offsetWidth;
    var height = $tip[0].offsetHeight;
    var offset = {
      top: placement === "bottom" ? pos.top + pos.height : pos.top - height,
      left: pos.left + pos.width / 2 - width / 2
    };
    $tip.css(offset);

    // Placing it may have narrowed (and so heightened) the tip.
    var actualWidth = $tip[0].offsetWidth;
    var actualHeight = $tip[0].offsetHeight;
    if (placement === "top" && actualHeight !== height) {
      offset.top = offset.top + height - actualHeight;
    }

    // Keep it off the page's left edge.
    var bodyLeft = document.body.getBoundingClientRect().left + window.scrollX;
    var bodyRight = bodyLeft + document.body.getBoundingClientRect().width;
    var delta = 0;
    if (offset.left < bodyLeft) delta = bodyLeft - offset.left;
    else if (offset.left + actualWidth > bodyRight) delta = bodyRight - (offset.left + actualWidth);
    offset.left += delta;
    $tip.css(offset);

    var arrowDelta = delta * 2 - width + actualWidth;
    $tip.find(".tooltip-arrow, .arrow").css("left", arrowDelta ? 50 * (1 - arrowDelta / $tip[0].offsetWidth) + "%" : "");
  }

  // Tips get an id, and the element they describe points at it with
  // aria-describedby while they show, so screen readers announce the text.
  var tipCount = 0;
  function describe($el, $tip, prefix) {
    tipCount += 1;
    var id = prefix + "-" + tipCount;
    $tip.attr("id", id);
    $el.attr("aria-describedby", id);
  }

  // Tooltips: the element's title, shown on hover or focus.
  UI.tooltips = function (selector) {
    $(selector).each(function () {
      var $el = $(this);
      if ($el.data("ui-tooltip")) return;
      $el.data("ui-tooltip", true);
      if ($el.attr("title")) {
        $el.attr("data-original-title", $el.attr("title")).attr("title", "");
      }
      var $tip = null;
      $el.on("mouseenter focusin", function () {
        // A button that's only an icon shows its name, which screen readers say already.
        var title = $el.attr("data-original-title");
        var text = title || $el.attr("aria-label");
        if (!text || $tip) return;
        $tip = $('<div class="tooltip fade" role="tooltip"><div class="tooltip-arrow"></div><div class="tooltip-inner"></div></div>');
        $tip.find(".tooltip-inner").text(text);
        if ($el.attr("data-keys")) {
          $tip.find(".tooltip-inner").append(" ", $("<kbd>").text(DABBLE.shortcuts.label($el.attr("data-keys"))));
        }
        if (title) { describe($el, $tip, "tooltip"); }
        place($tip, $el, "top");
        $tip.addClass("in");
      });
      // Not on click: a tap on a phone fires mouseenter and then click, and the
      // "mobile-friendly" tooltips are meant to show on tap.
      $el.on("mouseleave focusout", function () {
        if ($tip) {
          $tip.remove();
          $tip = null;
          $el.removeAttr("aria-describedby");
        }
      });
    });
  };

  // Popover: shows the element's data-content (HTML from the server) below it
  // until UI.hidePopover is called.
  UI.popover = function ($el) {
    if (!$el.length || $el.data("ui-popover")) return;
    var $tip = $('<div class="popover fade" role="tooltip"><div class="arrow"></div><div class="popover-content"></div></div>');
    $tip.find(".popover-content").html($el.attr("data-content"));
    describe($el, $tip, "popover");
    place($tip, $el, $el.attr("data-placement") || "bottom");
    $tip.addClass("in");
    $el.data("ui-popover", $tip);
  };

  UI.hidePopover = function ($el) {
    var $tip = $el.data("ui-popover");
    if (!$tip) return;
    $tip.removeClass("in");
    setTimeout(function () { $tip.remove(); }, 150);
    $el.removeData("ui-popover").removeAttr("aria-describedby");
  };
})(jQuery);
