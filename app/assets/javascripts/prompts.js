// The light bulb on Write (entries/_prompts) shows a writing prompt, and another one each time it's
// opened. A tap on the prompt calls add(question). opened(open) hears about each change, and
// returned() about the writer coming back from the template library, which opens in another tab. Returns
// a function that closes it.
(function() {
  window.DABBLE = window.DABBLE || {};

  DABBLE.prompts = function(add, opened, returned) {
    var bulb = document.getElementById("entry-bulb");
    if (!bulb) { return function() {}; }

    var panel = document.getElementById("entry-prompts");
    var prompts = Array.from(panel.querySelectorAll("button"));
    var current = -1;
    var show = function(open) {
      if (open === !panel.hidden) { return; }
      if (open) { current = (current + 1) % prompts.length; }
      panel.hidden = !open;
      bulb.setAttribute("aria-expanded", String(open));
      prompts.forEach(function(prompt, index) { prompt.hidden = index !== current; });
      if (opened) { opened(open); }
    };

    bulb.hidden = false;
    bulb.addEventListener("click", function() { show(panel.hidden); });
    prompts.forEach(function(prompt) {
      prompt.addEventListener("click", function() {
        show(false);
        add(prompt.querySelector(".j-question").textContent);
      });
    });

    var visiting = false;
    panel.querySelector("a").addEventListener("click", function() { visiting = true; });
    document.addEventListener("visibilitychange", function() {
      if (!visiting || document.visibilityState !== "visible" || !panel.isConnected) { return; }
      visiting = false;
      if (returned) { returned(); }
    });

    return function() { show(false); };
  };
})();
