// Read-only browser geometry probe for the disposable Version D demo.
// Pass inspectFocusLayout.toString() to the browser's evaluate API after
// rendering, resizing, scrolling, or closing a sheet. No jsdom geometry.
export function inspectFocusLayout() {
  const selectors = [".focus-deck-status", ".focus-middle", ".focus-more-cue", ".focus-dock"];
  const bounds = Object.fromEntries(selectors.map((selector) => {
    const element = document.querySelector(selector);
    if (!element) return [selector, null];
    const rect = element.getBoundingClientRect();
    return [selector, { top: rect.top, bottom: rect.bottom, height: rect.height }];
  }));
  const status = bounds[".focus-deck-status"];
  const middle = bounds[".focus-middle"];
  const dock = bounds[".focus-dock"];
  const more = bounds[".focus-more-cue"];
  const violations = [];
  if (!status || !middle || !dock) violations.push("Focus bands missing");
  else {
    if (status.bottom > middle.top + 1) violations.push("Status overlaps middle");
    if (middle.bottom > dock.top + 1) violations.push("Dock overlaps middle");
    if (more && (more.top < middle.bottom - 1 || more.bottom > dock.top + 1)) violations.push("MORE overlaps content or dock");
  }
  if (document.documentElement.scrollWidth > innerWidth + 1) violations.push("Horizontal overflow");
  const controls = [...document.querySelectorAll(".focus-dock button")].map((button) => {
    const rect = button.getBoundingClientRect();
    const name = button.getAttribute("aria-label") || button.textContent.trim();
    if (rect.width < 44 - 0.1 || rect.height < 44 - 0.1) violations.push(`Small dock target: ${name}`);
    return { name, width: rect.width, height: rect.height };
  });
  return { viewport: [innerWidth, innerHeight], flow: document.querySelector(".focus-deck")?.classList.contains("focus-deck--flow"), bounds, controls, violations };
}
