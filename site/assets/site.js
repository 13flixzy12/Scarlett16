// Scarlett16 site: the latest release from GitHub, the wiki's search, the exit code filter and the downloads list.
// Without JavaScript or GitHub every page still works: the links go to the releases page.
(function () {
  "use strict";
  var REPO = "13flixzy12/Scarlett16";
  var API = "https://api.github.com/repos/" + REPO + "/releases";
  // The page's language (the site is English, with Polish pages under /pl/).
  var PL = document.documentElement.lang === "pl";
  var LOCALE = PL ? "pl-PL" : "en-GB";
  var TXT = PL
    ? { github: "z GitHuba", earlier: "z wcześniejszego repozytorium", about: "około", checksum: "suma kontrolna",
        one: "pobranie", few: "pobrania", many: "pobrań", notes: "Opis wydania" }
    : { github: "from GitHub", earlier: "from an earlier repository", about: "about", checksum: "checksum",
        one: "download", few: "downloads", many: "downloads", notes: "Release notes" };
  function downloads(n) {
    // Polish: 1 pobranie, 2-4 pobrania (not 12-14), else pobrań
    if (n === 1) return TXT.one;
    var t = n % 10, h = n % 100;
    return t >= 2 && t <= 4 && !(h >= 12 && h <= 14) ? TXT.few : TXT.many;
  }

  function date(iso) {
    return new Date(iso).toLocaleDateString(LOCALE, { day: "numeric", month: "short", year: "numeric" });
  }
  function mb(bytes) {
    return (bytes / 1048576).toFixed(bytes < 104857600 ? 1 : 0) + " MB";
  }
  function el(tag, attrs, text) {
    var e = document.createElement(tag);
    Object.keys(attrs || {}).forEach(function (k) { e.setAttribute(k, attrs[k]); });
    if (text !== undefined) e.textContent = text;
    return e;
  }

  // The newest release: its number and date wherever the page asks for them.
  fetch(API + "/latest")
    .then(function (r) { return r.ok ? r.json() : null; })
    .then(function (rel) {
      if (!rel || !rel.tag_name) return;
      var v = rel.tag_name.replace(/^v/, "");
      document.querySelectorAll("[data-latest-version]").forEach(function (e) { e.textContent = v; });
      document.querySelectorAll("[data-latest-date]").forEach(function (e) { e.textContent = date(rel.published_at); });
      document.querySelectorAll("[data-latest-notes]").forEach(function (e) { e.href = rel.html_url; });
    })
    .catch(function () {});

  // Downloads of every release's zips as GitHub counts them (the app's Update downloads its zip from there too);
  // the checksum files are left out. Shown where the page asks, hidden if GitHub does not answer.
  // Downloads from the repository the builds were first published in, which no longer exists: an estimate the
  // maintainer gave (about 30 to 40), added to the total and named in its tooltip.
  var EARLIER = 35;
  function isZip(a) { return a.name.slice(-4) === ".zip"; }
  function count(n) { return n.toLocaleString(LOCALE); }
  if (document.querySelector("[data-downloads]")) {
    fetch(API + "?per_page=100")
      .then(function (r) { return r.ok ? r.json() : null; })
      .then(function (releases) {
        if (!releases) return;
        var total = 0;
        releases.forEach(function (rel) { rel.assets.filter(isZip).forEach(function (a) { total += a.download_count; }); });
        document.querySelectorAll("[data-downloads]").forEach(function (e) {
          e.textContent = count(total + EARLIER);
          e.title = count(total) + " " + TXT.github + " + " + TXT.about + " " + EARLIER + " " + TXT.earlier;
        });
        document.querySelectorAll("[data-downloads-row]").forEach(function (e) { e.hidden = false; });
      })
      .catch(function () {});
  }

  // A list filtered by what is typed: the wiki's pages, the exit codes.
  document.querySelectorAll("[data-filter]").forEach(function (input) {
    var items = document.querySelectorAll(input.getAttribute("data-filter"));
    var empty = document.querySelector(input.getAttribute("data-empty"));
    input.addEventListener("input", function () {
      var q = input.value.trim().toLowerCase().replace(/^\+/, "");
      var shown = 0;
      items.forEach(function (item) {
        var hit = !q || item.textContent.toLowerCase().indexOf(q) !== -1;
        item.hidden = !hit;
        if (hit) shown++;
      });
      if (empty) empty.hidden = shown !== 0;
    });
  });

  // The downloads page: every release, newest first, with its files and checksums.
  var list = document.getElementById("releases");
  if (list) {
    fetch(API + "?per_page=20")
      .then(function (r) { return r.ok ? r.json() : null; })
      .then(function (releases) {
        if (!releases || !releases.length) return;
        list.textContent = "";
        releases.forEach(function (rel) {
          var box = el("div", { "class": "hud wide release" });
          var title = el("div", { "class": "hud-title" });
          var name = el("span", {}, rel.name || rel.tag_name);
          if (rel.prerelease) name.appendChild(el("span", { "class": "tag-test" }, "test"));
          title.appendChild(name);
          title.appendChild(el("span", {}, date(rel.published_at)));
          box.appendChild(title);
          var body = el("div", { "class": "hud-body assets" });
          rel.assets.forEach(function (a) {
            var link = el("a", { href: a.browser_download_url });
            link.appendChild(el("b", {}, a.name));
            link.appendChild(el("span", {}, a.name.slice(-7) === ".sha256" ? TXT.checksum
              : mb(a.size) + " · " + count(a.download_count) + " " + downloads(a.download_count)));
            body.appendChild(link);
          });
          var notes = el("a", { href: rel.html_url });
          notes.appendChild(el("b", {}, TXT.notes));
          notes.appendChild(el("span", {}, "GitHub"));
          body.appendChild(notes);
          box.appendChild(body);
          list.appendChild(box);
        });
      })
      .catch(function () {});
  }
})();
