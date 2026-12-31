// What the pages do besides running demos: search, copy buttons, the theme, and
// the bits that follow the scroll.
const root = document.documentElement, up = root.dataset.up;
const $ = (q, from = document) => from.querySelector(q), $$ = (q, from = document) => [...from.querySelectorAll(q)];

// ---- theme ----
$(".theme-button").addEventListener("click", () => {
  const theme = root.dataset.theme === "light" ? "dark" : "light";
  const set = () => { root.dataset.theme = theme; document.dispatchEvent(new Event("themechange")); };
  try { localStorage.setItem("theme", theme); } catch {}
  document.startViewTransition && !matchMedia("(prefers-reduced-motion: reduce)").matches ? document.startViewTransition(set) : set();
});

// ---- copy ----
document.addEventListener("click", async (e) => {
  const button = e.target.closest?.(".copy");
  if (!button) return;
  await navigator.clipboard.writeText($("code", button.parentElement).textContent);
  button.classList.add("done");
  button.setAttribute("aria-label", "Copied");
  setTimeout(() => { button.classList.remove("done"); button.setAttribute("aria-label", "Copy"); }, 1600);
});

// ---- the rest of a demo's code ----
document.addEventListener("click", (e) => {
  const more = e.target.closest?.(".more");
  if (!more) return;
  const open = more.parentElement.classList.toggle("open");
  more.setAttribute("aria-expanded", open);
  more.textContent = open ? "Show less" : "Show code";
});

// ---- the list of pages, on small screens ----
const menu = $(".menu"), menuButton = $(".menu-button");
menuButton?.addEventListener("click", () => menuButton.setAttribute("aria-expanded", menu.classList.toggle("open")));
if (menu) {
  // The menu stays where it was from one page to the next.
  try { menu.scrollTop = sessionStorage.getItem("menu") ?? 0; } catch {}
  const here = $("[aria-current]", menu);
  if (here && (here.offsetTop < menu.scrollTop || here.offsetTop > menu.scrollTop + menu.clientHeight - 60)) menu.scrollTop = here.offsetTop - menu.clientHeight / 2;
  addEventListener("pagehide", () => { try { sessionStorage.setItem("menu", menu.scrollTop); } catch {} });
}

// ---- where on the page we are ----
const marks = $$(".toc li a").map((a) => [a, document.getElementById(decodeURIComponent(a.hash.slice(1)))]);
if (marks.length) {
  let was = null;
  const follow = () => {
    let on = null;
    for (const [a, h] of marks) if (h.getBoundingClientRect().top < 120) on = a;
    if (on === was) return;
    was?.classList.remove("on");
    on?.classList.add("on");
    was = on;

  };
  addEventListener("scroll", follow, { passive: true });
  follow();
}

// ---- the front page ----
if (document.body.classList.contains("home")) {
  // Each step lights the lines it is about: from the one that has its text to
  // the end of that declaration.
  const box = $(".walk-code"), pre = $("pre", box), lines = $$(".l", box);
  const range = (text) => {
    const from = lines.findIndex((l) => l.textContent.includes(text));
    if (lines[from].textContent.trimEnd().endsWith(";")) return [from, from];
    return [from, lines.findIndex((l, i) => i > from && l.textContent.trimEnd() === "    }")];
  };
  const steps = $$(".step");
  const watch = new IntersectionObserver((entries) => entries.forEach((e) => e.isIntersecting && light(e.target)), { rootMargin: "-48% 0px -48% 0px" });
  const light = (step) => {
    const text = step.dataset.lines;
    box.classList.toggle("lit", !!text);
    if (!text) return;
    const [from, to] = range(text);
    lines.forEach((l, i) => l.classList.toggle("on", i >= from && i <= to));
    pre.scrollTo({ top: lines[from].offsetTop - pre.offsetTop - 40, behavior: "smooth" });
  };
  steps.forEach((s) => watch.observe(s));

  // Links to the sources open them.
  const open = () => { const d = location.hash && $(location.hash); if (d?.tagName === "DETAILS") { d.open = true; d.scrollIntoView(); } };
  addEventListener("hashchange", open);
  open();
}

// ---- search ----
let find, pages;
async function openSearch() {
  if (!find) {
    find = document.createElement("dialog");
    find.className = "find";
    find.setAttribute("aria-label", "Search");
    find.innerHTML = `<input type="search" placeholder="Search pages and options" aria-label="Search" role="combobox" aria-expanded="true" aria-controls="found" autocomplete="off" spellcheck="false"><ol id="found" role="listbox"></ol>`;
    document.body.append(find);
    find.addEventListener("click", (e) => e.target === find && find.close());
    const input = $("input", find);
    input.addEventListener("input", () => show(input.value));
    input.addEventListener("keydown", (e) => {
      const all = $$("a", find), at = all.findIndex((a) => a.ariaSelected === "true");
      if (e.key === "Enter") all[at]?.click();
      else if (e.key === "ArrowDown" || e.key === "ArrowUp") select(all, (at + (e.key === "ArrowDown" ? 1 : all.length - 1)) % all.length);
      else return;
      e.preventDefault();
    });
  }
  if (!find.open) find.showModal();
  const input = $("input", find);
  input.select();
  pages ??= await (await fetch(up + "search.json")).json();
  show(input.value);
}
function select(all, i) {
  all.forEach((a, j) => (a.ariaSelected = String(i === j)));
  all[i]?.scrollIntoView({ block: "nearest" });
}
function show(query) {
  const words = query.toLowerCase().split(/\s+/).filter(Boolean);
  const hits = [];
  for (const p of pages) {
    const title = p.title.toLowerCase(), all = `${title} ${p.summary} ${p.headings.map((h) => h[0]).join(" ")} ${p.text}`.toLowerCase();
    if (!words.every((w) => all.includes(w))) continue;
    let score = 0;
    for (const w of words) score += title === w ? 100 : title.startsWith(w) ? 60 : title.includes(w) ? 30 : p.summary.toLowerCase().includes(w) ? 10 : 1;
    const heading = words.length && score < 60 && p.headings.find((h) => words.every((w) => h[0].toLowerCase().includes(w)));
    hits.push({ p, score: score + (heading ? 20 : 0), heading });
  }
  hits.sort((a, b) => b.score - a.score);
  const list = $("ol", find);
  list.replaceChildren(...hits.slice(0, 12).map(({ p, heading }) => {
    const li = document.createElement("li"), a = document.createElement("a");
    const add = (tag, text) => a.append(Object.assign(document.createElement(tag), { textContent: text }));
    a.href = `${up}docs/${p.slug}/${heading ? "#" + heading[1] : ""}`;
    a.role = "option";
    a.tabIndex = -1;
    add("strong", heading ? `${p.title}: ${heading[0]}` : p.title);
    add("em", p.group);
    add("span", p.summary);
    a.addEventListener("pointermove", () => select($$("a", find), $$("a", find).indexOf(a)));
    a.addEventListener("click", () => find.close());
    li.append(a);
    return li;
  }));
  if (!hits.length) list.append(Object.assign(document.createElement("li"), { className: "none", textContent: `Nothing about “${query}”.` }));
  select($$("a", find), 0);
}
$(".search-button").addEventListener("click", openSearch);
document.addEventListener("keydown", (e) => {
  const typing = /^(INPUT|TEXTAREA|CANVAS)$/.test(document.activeElement?.tagName);
  if ((e.key.toLowerCase() === "k" && (e.ctrlKey || e.metaKey) && document.activeElement?.tagName !== "CANVAS") || (e.key === "/" && !typing)) { e.preventDefault(); openSearch(); }
});
