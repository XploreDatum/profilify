// Copy buttons and the "try a profile name" preview. The page works without this file.
(function () {
  "use strict";

  // Copy buttons stay hidden unless the Clipboard API is available.
  if (navigator.clipboard && window.isSecureContext) {
    document.querySelectorAll("button.copy[data-copy]").forEach(function (button) {
      var source = document.getElementById(button.dataset.copy);
      if (!source) return;
      button.hidden = false;
      button.setAttribute("aria-label", "Copy code");
      var timer;
      button.addEventListener("click", function () {
        navigator.clipboard.writeText(source.innerText.trim()).then(
          function () { flash(button, "Copied"); },
          function () { flash(button, "Press ⌘C to copy"); selectText(source); }
        );
      });
      function flash(el, text) {
        clearTimeout(timer);
        el.textContent = text;
        timer = setTimeout(function () { el.textContent = "Copy"; }, 1800);
      }
    });
  }

  function selectText(node) {
    var range = document.createRange();
    range.selectNodeContents(node);
    var sel = window.getSelection();
    sel.removeAllRanges();
    sel.addRange(range);
  }

  // Live preview of a profile's exports. Mirrors the app's name rules.
  var input = document.getElementById("try-name");
  if (!input) return;
  var targets = document.querySelectorAll("[data-name]");
  var error = document.querySelector(".try-error");
  var valid = /^[a-z][a-z0-9_-]{0,30}$/;
  var lastGood = input.value;

  input.addEventListener("input", function () {
    var name = input.value.trim();
    var problem = "";
    if (!name) problem = "Enter a name.";
    else if (!/^[a-z]/.test(name)) problem = "Start with a lowercase letter (a–z).";
    else if (!valid.test(name)) problem = "Use only lowercase letters, digits, “-” and “_”.";

    input.setAttribute("aria-invalid", problem ? "true" : "false");
    error.textContent = problem;
    if (problem) return;
    lastGood = name;
    targets.forEach(function (el) { el.textContent = lastGood; });
  });
})();


// Light / Dark / System theme switch. System removes the override and follows the OS.
(function () {
  var root = document.documentElement;
  var buttons = document.querySelectorAll("[data-theme-choice]");
  function current() { return root.dataset.theme || "system"; }
  function sync() {
    buttons.forEach(function (b) { b.setAttribute("aria-pressed", String(b.dataset.themeChoice === current())); });
  }
  buttons.forEach(function (b) {
    b.addEventListener("click", function () {
      var choice = b.dataset.themeChoice;
      if (choice === "system") { delete root.dataset.theme; } else { root.dataset.theme = choice; }
      try { if (choice === "system") localStorage.removeItem("theme"); else localStorage.setItem("theme", choice); } catch (e) {}
      sync();
    });
  });
  sync();
})();
