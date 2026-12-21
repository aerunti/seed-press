// Adds a show/hide password eye button to every password input on the page.
(function () {
  function enhance(input, showLabel, hideLabel, eye, eyeOff) {
    if (input.getAttribute("data-pw-enhanced") === "1" || !input.parentNode) {
      return;
    }
    input.setAttribute("data-pw-enhanced", "1");
    var wrap = document.createElement("span");
    wrap.className = "pw-wrap";
    input.parentNode.insertBefore(wrap, input);
    wrap.appendChild(input);
    var button = document.createElement("button");
    button.type = "button";
    button.className = "pw-toggle";
    button.setAttribute("aria-label", showLabel);
    button.setAttribute("aria-pressed", "false");
    button.setAttribute("title", showLabel);
    button.innerHTML = eye;
    button.addEventListener("click", function (event) {
      event.preventDefault();
      event.stopPropagation();
      var shown = input.type === "password";
      input.type = shown ? "text" : "password";
      button.setAttribute("aria-pressed", shown ? "true" : "false");
      button.setAttribute("aria-label", shown ? hideLabel : showLabel);
      button.setAttribute("title", shown ? hideLabel : showLabel);
      button.innerHTML = shown ? eyeOff : eye;
    });
    wrap.appendChild(button);
  }

  function init() {
    var script = document.querySelector('script[src="/password-toggle.js"]');
    var showLabel = (script && script.getAttribute("data-show")) || "Show password";
    var hideLabel = (script && script.getAttribute("data-hide")) || "Hide password";
    var eye = '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true" focusable="false"><path d="M1 12s4-8 11-8 11 8 11 8-4 8-11 8-11-8-11-8z"/><circle cx="12" cy="12" r="3"/></svg>';
    var eyeOff = '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true" focusable="false"><path d="M17.94 17.94A10.07 10.07 0 0 1 12 20c-7 0-11-8-11-8a18.45 18.45 0 0 1 5.06-5.94M9.9 4.24A9.12 9.12 0 0 1 12 4c7 0 11 8 11 8a18.5 18.5 0 0 1-2.16 3.19m-6.72-1.07a3 3 0 1 1-4.24-4.24"/><line x1="1" y1="1" x2="23" y2="23"/></svg>';
    var inputs = document.querySelectorAll('input[type="password"]');
    var i = 0;
    while (i < inputs.length) {
      enhance(inputs[i], showLabel, hideLabel, eye, eyeOff);
      i = i + 1;
    }
  }

  if (document.readyState === "loading") {
    document.addEventListener("DOMContentLoaded", init);
  } else {
    init();
  }
})();
