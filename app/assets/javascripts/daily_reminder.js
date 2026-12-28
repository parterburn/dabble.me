// Settings → Daily reminder, on an Android phone (registrations/_daily_reminder): asks for
// notifications, and tells the server where to send this browser's and when.
(function(){
  $(function() {
    var card = document.getElementById("daily-reminder");
    // Browsers inside other apps have no notifications.
    if (!card || !("serviceWorker" in navigator && "PushManager" in window && "Notification" in window)) { return; }

    var hour = card.querySelector("select");
    var button = card.querySelector("button");
    var status = card.querySelector("[role=status]");
    var on = false;

    function show(isOn, message) {
      on = isOn;
      button.textContent = on ? "Turn off" : "Turn on";
      button.classList.toggle("button-primary", !on);
      button.classList.toggle("button-secondary", on);
      status.textContent = message || "";
    }

    function chosenTime() {
      return hour.options[hour.selectedIndex].text;
    }

    function blocked() {
      show(false, "Notifications are blocked for this site. Allow them in your browser's settings for it, then try again.");
    }

    function send(method, body) {
      var token = document.querySelector('meta[name="csrf-token"]');
      return fetch(card.dataset.path, {
        method: method,
        credentials: "same-origin",
        headers: {
          "Content-Type": "application/json",
          Accept: "application/json",
          "X-CSRF-Token": token ? token.content : ""
        },
        body: body && JSON.stringify(body)
      }).then(function(response) {
        if (!response.ok) { throw { status: response.status }; }
      });
    }

    function save(subscription) {
      var details = subscription.toJSON();
      return send("PUT", { push_reminder: {
        endpoint: details.endpoint, p256dh_key: details.keys.p256dh, auth_key: details.keys.auth, hour: hour.value
      } }).then(function() {
        show(true, "On for this phone, every day at " + chosenTime() + ".");
      });
    }

    function currentSubscription() {
      return navigator.serviceWorker.getRegistration("/").then(function(registration) {
        return registration ? registration.pushManager.getSubscription() : null;
      });
    }

    function turnOn() {
      return Notification.requestPermission().then(function(permission) {
        if (permission === "denied") { return blocked(); }
        if (permission !== "granted") { return show(false); } // closed without an answer
        return navigator.serviceWorker.register("/sw.js")
          .then(function() { return navigator.serviceWorker.ready; })
          .then(function(registration) {
            // One left from before may be for an old key, which the browser won't replace itself.
            return registration.pushManager.getSubscription()
              .then(function(old) { return old && old.unsubscribe(); })
              .then(function() {
                return registration.pushManager.subscribe({ userVisibleOnly: true, applicationServerKey: card.dataset.key });
              });
          })
          .then(save);
      });
    }

    function turnOff() {
      return send("DELETE")
        .then(currentSubscription)
        .then(function(subscription) { return subscription && subscription.unsubscribe(); })
        .then(function() { show(false, "Off for this phone."); });
    }

    // One thing at a time, with the button and the time held until it's done.
    function run(action, problem) {
      button.disabled = hour.disabled = true;
      return action()
        .catch(function(error) {
          // 422: its notifications go through a service we don't send to (PushReminder::PUSH_HOSTS).
          show(on, error && error.status === 422 ? "This browser can't get reminders. Try Chrome or Firefox." : problem);
        })
        .then(function() { button.disabled = hour.disabled = false; });
    }

    button.addEventListener("click", function() {
      run(on ? turnOff : turnOn, "That didn't work. Check your connection and try again.");
    });

    hour.addEventListener("change", function() {
      if (!on) { return; }
      run(function() {
        return currentSubscription().then(save);
      }, "The new time wasn't saved. Check your connection and try again.");
    });

    // On only if the browser still agrees: notifications can be turned off in its settings.
    if (Notification.permission === "denied") {
      blocked();
      card.hidden = false;
    } else {
      currentSubscription().catch(function() { return null; }).then(function(subscription) {
        var isOn = card.dataset.on === "true" && Notification.permission === "granted" && !!subscription;
        show(isOn, isOn ? "On for this phone, every day at " + chosenTime() + "." : "");
        card.hidden = false;
      });
    }
  });
}());
