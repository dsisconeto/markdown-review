"use strict";

const content = document.querySelector("main");
const menu = document.querySelector("menu");
let model;
let drag;
let selection;
let hoverTimer;
let viewportFrame;
let expanded = new Set();

function post(action, params = {}) {
  window.webkit.messageHandlers.pullRequest.postMessage({ action, generation: model.generation, ...params });
}

function tokenAt(line, column) {
  const names = /[\p{L}_][\p{L}\p{N}_]*/gu;
  for (const match of line.matchAll(names)) {
    if (column >= match.index && column < match.index + match[0].length) return { character: match.index, token: match[0] };
  }
  return { character: column, token: "" };
}

function position(event, row, code) {
  const caret = document.caretRangeFromPoint(event.clientX, event.clientY);
  let column = 0;
  if (caret && code.contains(caret.startContainer)) {
    const before = document.createRange();
    before.setStart(code, 0);
    before.setEnd(caret.startContainer, caret.startOffset);
    column = before.toString().length;
  }
  const side = row.new == null ? "LEFT" : "RIGHT";
  const line = row.new ?? row.old;
  return { first: line, last: line, side, ...tokenAt(row.text, column) };
}

function button(title, label, onClick) {
  const element = document.createElement("button");
  element.textContent = title;
  element.setAttribute("aria-label", label);
  element.addEventListener("click", onClick);
  return element;
}

function textElement(tag, text, className) {
  const element = document.createElement(tag);
  element.textContent = text;
  if (className) element.className = className;
  return element;
}

function linesFor(row) {
  if (row.kind !== "gap" || !expanded.has(row.contextStart)) return [row];
  const lines = model.complete.slice(row.contextStart - 1, row.contextEnd);
  return [row, ...lines.map((text, index) => ({ kind: "expanded", text, old: row.contextStart + index + (row.old ?? 0), new: row.contextStart + index, threads: [] }))];
}

function redraw() {
  content.replaceChildren();
  const fragment = document.createDocumentFragment();
  for (const row of model.rows.flatMap(linesFor)) {
    if (row.kind === "hunk" || row.kind === "gap" || row.kind === "removal-anchor") {
      const bar = textElement("div", row.text, row.kind);
      if (row.kind === "gap") {
        const toggle = button(expanded.has(row.contextStart) ? "Recolher contexto" : row.text, row.text, () => {
          const top = window.scrollY;
          if (expanded.has(row.contextStart)) expanded.delete(row.contextStart);
          else expanded.add(row.contextStart);
          redraw();
          window.scrollTo(window.scrollX, top);
          saveViewport();
        });
        bar.replaceChildren(toggle);
      }
      fragment.append(bar);
      for (const thread of row.threads) fragment.append(textElement("div", thread, "thread"));
      continue;
    }
    const line = document.createElement("div");
    line.className = "line " + row.kind;
    line.dataset.line = row.new ?? row.old;
    line.dataset.side = row.new == null ? "LEFT" : "RIGHT";
    const old = textElement("span", row.old ?? "", "number");
    const current = textElement("span", row.new ?? "", "number");
    const controls = textElement("span", "", "gutter");
    const code = textElement("code", row.text, "symbol");
    if (model.language && window.hljs?.getLanguage(model.language) && row.text.trim()) {
      const highlighted = window.hljs.highlight(row.text, { language: model.language, ignoreIllegals: true });
      code.innerHTML = highlighted.value;
    }
    const anchor = { first: Number(line.dataset.line), last: Number(line.dataset.line), side: line.dataset.side };
    controls.append(button(model.draftLines.includes(anchor.last) ? "●" : "+", "Comentar linha " + anchor.last,
                           () => post("comment", selection?.side === anchor.side && [selection.first, selection.last].includes(anchor.last) ? selection : anchor)));
    if (row.implementation != null) {
      controls.append(button(row.direction ?? "↕", "Ir para implementação", () => post("implementation", { ...anchor, character: row.implementation })));
    }
    line.append(old, current, controls, code);
    code.addEventListener("mousedown", event => { drag = position(event, row, code); });
    code.addEventListener("mouseup", event => {
      selection = position(event, row, code);
      if (drag?.side === selection.side) selection.first = drag.first;
      drag = null;
      post(event.metaKey ? "definition" : "select", selection);
    });
    code.addEventListener("mousemove", event => {
      clearTimeout(hoverTimer);
      if (event.buttons || !model.capabilities.includes("hover")) return;
      const target = position(event, row, code);
      const generation = model.generation;
      if (target.token) hoverTimer = setTimeout(() => {
        if (model.generation === generation) post("hover", { ...target, passive: true });
      }, 480);
    });
    code.addEventListener("mouseleave", () => {
      clearTimeout(hoverTimer);
    });
    code.addEventListener("contextmenu", event => {
      event.preventDefault();
      selection = position(event, row, code);
      const items = [
        ["definition", "Ir para definição"], ["typeDefinition", "Ir para definição de tipo"],
        ["implementation", "Implementações"], ["references", "Encontrar usos"],
        ["hover", "Documentação rápida"], ["callHierarchy", "Hierarquia de chamadas"],
      ].filter(([action]) => selection.side === "RIGHT" && model.capabilities.includes(action));
      items.push(["comment", "Comentar seleção"]);
      menu.replaceChildren(...items.map(([action, label]) => button(label, label, () => {
        post(action, selection);
        menu.hidden = true;
      })));
      menu.style.left = Math.min(event.clientX, innerWidth - 205) + "px";
      menu.style.top = Math.min(event.clientY, innerHeight - (items.length * 28)) + "px";
      menu.hidden = false;
    });
    fragment.append(line);
    for (const thread of row.threads) fragment.append(textElement("div", thread, "thread"));
  }
  content.append(fragment);
}

function render(incoming) {
  const changed = model?.generation !== incoming.generation;
  const y = scrollY;
  model = incoming;
  if (changed) {
    clearTimeout(hoverTimer);
    if (viewportFrame != null) cancelAnimationFrame(viewportFrame);
    viewportFrame = undefined;
    expanded = new Set(model.expanded);
    selection = undefined;
    drag = undefined;
    menu.hidden = true;
    menu.replaceChildren();
  }
  redraw();
  if (!changed) window.scrollTo(scrollX, y);
  else if (model.scroll != null) window.scrollTo(0, model.scroll);
  else {
    const target = content.querySelector("[data-line='" + model.jump + "'][data-side='" + model.side + "']");
    target?.classList.add("focused");
    target?.scrollIntoView({ block: "center" });
  }
}

document.addEventListener("click", event => {
  if (!menu.contains(event.target)) menu.hidden = true;
});
document.addEventListener("keydown", event => {
  document.body.classList.toggle("command", event.metaKey);
  if (event.key === "Escape") { menu.hidden = true; post("leave"); }
  if (!selection) return;
  const key = event.key.toLowerCase();
  let action;
  if (key === "f12") action = "definition";
  if (key === "b" && event.metaKey && event.shiftKey) action = "typeDefinition";
  if (key === "b" && event.metaKey && event.altKey) action = "implementation";
  if (key === "f7" && event.altKey) action = "references";
  if (key === "j" && event.ctrlKey) action = "hover";
  if (key === "h" && event.ctrlKey && event.altKey) action = "callHierarchy";
  if (action) { event.preventDefault(); post(action, selection); }
});
document.addEventListener("keyup", event => document.body.classList.toggle("command", event.metaKey));
function saveViewport() {
  if (model) post("viewport", { offset: scrollY, expanded: [...expanded] });
}

window.addEventListener("scroll", () => {
  if (viewportFrame != null) return;
  const generation = model?.generation;
  viewportFrame = requestAnimationFrame(() => {
    viewportFrame = undefined;
    if (model?.generation === generation) saveViewport();
  });
});
