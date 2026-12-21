// Option search, plus opening folded sub-options when an anchor points into them.
(() => {
  const root = document.documentElement.dataset.root || "";

  // ---- open the <details> around the target ------------------------------
  function reveal(hash) {
    if (!hash) return;
    const el = document.getElementById(decodeURIComponent(hash.slice(1)));
    if (!el) return;
    for (let d = el.parentElement; d; d = d.parentElement) {
      if (d.tagName === "DETAILS") d.open = true;
    }
    el.scrollIntoView();
  }
  window.addEventListener("hashchange", () => reveal(location.hash));

  // On phones the site menu sits above the content: start it folded.
  document.addEventListener("DOMContentLoaded", () => {
    if (matchMedia("(max-width: 800px)").matches) {
      document.querySelectorAll(".sidebar details").forEach((d) => (d.open = false));
    }
  });
  document.addEventListener("DOMContentLoaded", () => reveal(location.hash));

  // ---- expand / collapse all ---------------------------------------------
  document.addEventListener("click", (e) => {
    const btn = e.target.closest(".toggle-all");
    if (!btn) return;
    const open = btn.textContent === "Expand all";
    document.querySelectorAll("main details.variant").forEach((d) => (d.open = open));
    btn.textContent = open ? "Collapse all" : "Expand all";
  });

  // ---- search ------------------------------------------------------------
  document.addEventListener("DOMContentLoaded", () => {
    const input = document.getElementById("search");
    const list = document.getElementById("search-results");
    const index = window.HARMONIX_SEARCH || [];
    let selected = 0;

    function score(name, desc, terms) {
      const n = name.toLowerCase();
      let s = 0;
      for (const t of terms) {
        const i = n.indexOf(t);
        if (i >= 0) s += i === 0 ? 30 : n.endsWith(t) ? 20 : 10;
        else if (desc.toLowerCase().includes(t)) s += 2;
        else return 0;
      }
      return s - name.length / 100; // shorter (shallower) paths first
    }

    function render() {
      const terms = input.value.trim().toLowerCase().split(/\s+/).filter(Boolean);
      if (!terms.length) { list.hidden = true; return; }
      const hits = [];
      for (const [name, url, desc] of index) {
        const s = score(name, desc, terms);
        if (s > 0) hits.push([s, name, url, desc]);
      }
      hits.sort((a, b) => b[0] - a[0]);
      selected = 0;
      list.replaceChildren(
        ...hits.slice(0, 40).map(([, name, url, desc], i) => {
          const li = document.createElement("li");
          if (i === 0) li.className = "selected";
          const a = document.createElement("a");
          a.href = root + url;
          const code = document.createElement("code");
          code.textContent = name;
          const small = document.createElement("small");
          small.textContent = desc;
          a.append(code, small);
          li.append(a);
          return li;
        }),
      );
      if (!hits.length) {
        const li = document.createElement("li");
        li.innerHTML = "<small>No options match.</small>";
        list.replaceChildren(li);
      }
      list.hidden = false;
    }

    function move(delta) {
      const items = list.querySelectorAll("li");
      if (!items.length) return;
      items[selected]?.classList.remove("selected");
      selected = (selected + delta + items.length) % items.length;
      items[selected].classList.add("selected");
      items[selected].scrollIntoView({ block: "nearest" });
    }

    input.addEventListener("input", render);
    input.addEventListener("keydown", (e) => {
      if (e.key === "ArrowDown") { e.preventDefault(); move(1); }
      else if (e.key === "ArrowUp") { e.preventDefault(); move(-1); }
      else if (e.key === "Enter") {
        const a = list.querySelectorAll("li a")[selected];
        if (a) { list.hidden = true; location.href = a.href; }
      } else if (e.key === "Escape") { list.hidden = true; input.blur(); }
    });
    input.addEventListener("focus", render);
    document.addEventListener("click", (e) => { if (!e.target.closest(".search")) list.hidden = true; });
    document.addEventListener("keydown", (e) => {
      if (e.key === "/" && document.activeElement !== input) { e.preventDefault(); input.focus(); }
    });
  });
})();
