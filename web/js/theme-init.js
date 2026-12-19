(function () {
  "use strict";
  try {
    var savedTheme = localStorage.getItem("bhpTheme") || localStorage.getItem("inventarisTheme");
    if (savedTheme === "dark" || savedTheme === "light") {
      document.documentElement.dataset.theme = savedTheme;
    }
  } catch (e) {}
}());
