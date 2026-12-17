// Shared site behaviour: four-state theme + time zone, page scrollbar state,
// selection/drag guards, copy buttons.

const root = document.documentElement;
const MODE_KEY = "mg-theme";
const TZ_KEY = "mg-tz";
const MODE_LABEL = { system: "System", light: "Light", dark: "Dark", scheduled: "Scheduled" };

function defaultZone() {
  try {
    return Intl.DateTimeFormat().resolvedOptions().timeZone || "UTC";
  } catch {
    return "UTC";
  }
}

function readState() {
  return {
    mode: sessionStorage.getItem(MODE_KEY) || "system",
    tz: sessionStorage.getItem(TZ_KEY) || defaultZone(),
  };
}

function resolveTheme(mode, tz) {
  if (mode === "light") return "light";
  if (mode === "dark") return "dark";
  if (mode === "scheduled") {
    let hour = new Date().getHours();
    try {
      hour = Number(new Intl.DateTimeFormat("en-GB", {
        timeZone: tz,
        hour: "2-digit",
        hour12: false,
      }).format(new Date()));
    } catch {
      hour = new Date().getHours();
    }
    return hour >= 7 && hour < 19 ? "light" : "dark";
  }
  return matchMedia("(prefers-color-scheme: dark)").matches ? "dark" : "light";
}

const drawer = document.getElementById("theme-drawer");
const themeBtn = document.getElementById("theme-btn");
const themeLabel = document.getElementById("theme-label");
const modeButtons = [...document.querySelectorAll("[data-theme-mode]")];
const tzSelect = document.getElementById("theme-tz");

function paint() {
  const state = readState();
  const theme = resolveTheme(state.mode, state.tz);
  root.dataset.theme = theme;
  root.dataset.scheme = state.mode;
  root.dataset.tz = state.tz;
  if (themeLabel) themeLabel.textContent = MODE_LABEL[state.mode] || "System";
  modeButtons.forEach(btn => {
    const on = btn.dataset.themeMode === state.mode;
    btn.classList.toggle("is-on", on);
    btn.setAttribute("aria-pressed", on ? "true" : "false");
  });
  if (tzSelect && tzSelect.value !== state.tz) {
    if (![...tzSelect.options].some(o => o.value === state.tz)) {
      const option = document.createElement("option");
      option.value = state.tz;
      option.textContent = state.tz;
      tzSelect.append(option);
    }
    tzSelect.value = state.tz;
  }
}

function populateZones() {
  if (!tzSelect) return;
  let zones = [];
  try {
    if (typeof Intl.supportedValuesOf === "function") zones = Intl.supportedValuesOf("timeZone");
  } catch {
    zones = [];
  }
  if (!zones.length) {
    zones = [
      "UTC", "Asia/Shanghai", "Asia/Tokyo", "Asia/Singapore", "Europe/London",
      "Europe/Berlin", "America/New_York", "America/Los_Angeles", "Australia/Sydney",
    ];
  }
  const frag = document.createDocumentFragment();
  for (const zone of zones) {
    const option = document.createElement("option");
    option.value = zone;
    option.textContent = zone;
    frag.append(option);
  }
  tzSelect.append(frag);
  tzSelect.value = readState().tz;
}

populateZones();
paint();

if (themeBtn && drawer) {
  const close = () => {
    drawer.hidden = true;
    themeBtn.setAttribute("aria-expanded", "false");
  };
  themeBtn.addEventListener("click", () => {
    const open = drawer.hidden;
    drawer.hidden = !open;
    themeBtn.setAttribute("aria-expanded", open ? "true" : "false");
    if (open) {
      const first = drawer.querySelector(".theme-opt");
      if (first) first.focus();
    }
  });
  document.addEventListener("click", event => {
    if (drawer.hidden) return;
    if (drawer.contains(event.target) || themeBtn.contains(event.target)) return;
    close();
  });
  document.addEventListener("keydown", event => {
    if (event.key === "Escape" && !drawer.hidden) {
      close();
      themeBtn.focus();
    }
  });
}

modeButtons.forEach(btn => {
  btn.addEventListener("click", () => {
    sessionStorage.setItem(MODE_KEY, btn.dataset.themeMode);
    paint();
  });
});

if (tzSelect) {
  tzSelect.addEventListener("change", () => {
    sessionStorage.setItem(TZ_KEY, tzSelect.value);
    paint();
  });
}

matchMedia("(prefers-color-scheme: dark)").addEventListener("change", paint);
setInterval(paint, 30000);
addEventListener("pageshow", paint);

// Hide the page scrollbar thumb while at the top; the track keeps its width.
const markTop = () => root.classList.toggle("at-top", scrollY <= 0);
addEventListener("scroll", markTop, { passive: true });
markTop();

// Non-interactive areas cannot be selected, dragged, or Ctrl/Cmd+A selected.
addEventListener("dragstart", event => event.preventDefault());
addEventListener("keydown", event => {
  if (!(event.ctrlKey || event.metaKey) || event.key.toLowerCase() !== "a") return;
  const target = event.target;
  const inField = target && target.closest && target.closest("input, textarea");
  if (inField) return;
  const inCode = target && target.closest && target.closest("pre, code");
  event.preventDefault();
  if (inCode) {
    const block = target.closest("pre") || target.closest("code");
    const range = document.createRange();
    range.selectNodeContents(block);
    const selection = getSelection();
    selection.removeAllRanges();
    selection.addRange(range);
  }
});

// Copy-to-clipboard strips.
document.querySelectorAll("[data-copy]").forEach(button => {
  const original = button.textContent;
  button.addEventListener("click", async () => {
    const text = button.dataset.copy;
    let done = false;
    try {
      await navigator.clipboard.writeText(text);
      done = true;
    } catch {
      const temp = document.createElement("textarea");
      temp.value = text;
      temp.setAttribute("readonly", "");
      temp.style.position = "fixed";
      temp.style.opacity = "0";
      document.body.append(temp);
      temp.select();
      try { done = document.execCommand("copy"); } catch { done = false; }
      temp.remove();
    }
    button.textContent = done ? "Copied" : "Select";
    setTimeout(() => { button.textContent = original; }, 1600);
  });
});
