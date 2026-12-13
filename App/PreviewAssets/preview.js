"use strict";

const preview = document.getElementById("preview");
const SVG = "http://www.w3.org/2000/svg";
const svgElements = new Set([
  "svg", "g", "defs", "marker", "clipPath", "mask", "linearGradient", "radialGradient", "stop",
  "path", "line", "rect", "circle", "ellipse", "polygon", "polyline", "text", "tspan", "title", "desc", "use"
]);
const svgAttributes = new Set([
  "id", "class", "viewBox", "preserveAspectRatio", "width", "height", "x", "y", "x1", "x2", "y1", "y2",
  "cx", "cy", "r", "rx", "ry", "dx", "dy", "d", "points", "transform", "text-anchor", "dominant-baseline",
  "alignment-baseline", "font-size", "font-weight", "font-family", "fill", "stroke", "stroke-width",
  "stroke-dasharray", "stroke-linecap", "stroke-linejoin", "fill-opacity", "stroke-opacity", "opacity",
  "marker-start", "marker-mid", "marker-end", "markerWidth", "markerHeight", "markerUnits", "refX", "refY",
  "orient", "clip-path", "mask", "offset", "stop-color", "stop-opacity", "role", "aria-roledescription",
  "aria-labelledby", "aria-describedby", "href", "data-look"
]);
const svgPaint = new Set([
  "fill", "stroke", "stroke-width", "stroke-dasharray", "stroke-linecap", "stroke-linejoin", "fill-opacity",
  "stroke-opacity", "opacity", "font-size", "font-family", "font-weight", "color", "text-anchor",
  "dominant-baseline", "alignment-baseline"
]);
const target = "[A-Za-z_][A-Za-z0-9_.:-]*";
const fragment = new RegExp("^#" + target + "$");
const localURL = new RegExp("^url\\(#" + target + "\\)$", "i");

function element(tag, children = []) {
  const node = document.createElement(tag);
  node.append(...children);
  return node;
}

function code(text, block) {
  const value = element("code", [text]);
  return block ? element("pre", [value]) : value;
}

function overflow(node, className = "") {
  const wrapper = element("div", [node]);
  wrapper.className = "overflow " + className;
  return wrapper;
}

function math(value, displayMode) {
  const content = element(displayMode ? "div" : "span");
  try {
    if (value.body.length > 8192) throw new Error("Expression too large");
    let blocked = false;
    katex.render(value.body, content, {
      displayMode, throwOnError: true, maxExpand: 500, maxSize: 12,
      macros: Object.create(null),
      trust: () => { blocked = true; return false; }
    });
    if (blocked) throw new Error("Unsupported TeX command");
    return displayMode ? overflow(content, "math-display") : content;
  } catch {
    return code(value.source, displayMode);
  }
}

function safeSVGValue(value) {
  return !/[<>{};\\]/.test(value) && (!/url\s*\(/i.test(value) || localURL.test(value));
}

// Rebuild a small, inert SVG tree. Drop stylesheets, links, listeners, HTML,
// images, animations and every reference except IDs inside this diagram.
function copySVG(source, namespace) {
  if (source.namespaceURI !== SVG || !svgElements.has(source.localName)) return null;
  const output = document.createElementNS(SVG, source.localName);
  for (const attribute of source.attributes) {
    const name = attribute.localName;
    let value = attribute.value.trim();
    if (!svgAttributes.has(name) || !safeSVGValue(value)) continue;
    if (name === "id") value = namespace + value;
    if (name === "href") {
      if (!fragment.test(value)) continue;
      value = "#" + namespace + value.slice(1);
    }
    if (localURL.test(value)) value = value.replace("#", "#" + namespace);
    if (name === "aria-labelledby" || name === "aria-describedby") {
      value = value.split(/\s+/).map(id => namespace + id).join(" ");
    }
    output.setAttribute(name, value);
  }
  for (const declaration of (source.getAttribute("style") || "").split(";")) {
    const colon = declaration.indexOf(":");
    if (colon < 0) continue;
    const name = declaration.slice(0, colon).trim();
    const value = declaration.slice(colon + 1).trim();
    if (svgPaint.has(name) && safeSVGValue(value) && !/url/i.test(value)) {
      output.style.setProperty(name, value);
    }
  }
  for (const child of source.childNodes) {
    if (child.nodeType === Node.TEXT_NODE) output.append(child.textContent);
    if (child.nodeType === Node.ELEMENT_NODE) {
      const safeChild = copySVG(child, namespace);
      if (safeChild) output.append(safeChild);
    }
  }
  return output;
}

let diagramID = 0;
function supportedDiagram(text) {
  const declaration = text.split(/\r?\n/).find(line => line.trim() && !line.trimStart().startsWith("%%"))?.trim();
  return declaration && /^(?:flowchart|graph|sequenceDiagram|classDiagram(?:-v2)?|stateDiagram(?:-v2)?|erDiagram)\b/.test(declaration)
    && !/^\s*---\s*$/m.test(text)
    && !/%%\s*\{|^\s*(?:click|link|links)\s|\b(?:href|src)\s*=|(?:https?|file|ftp|data|javascript):|\/\/|@\{|\burl\s*\(/im.test(text);
}

async function diagram(value) {
  const id = "vellum-diagram-" + ++diagramID;
  try {
    if (value.body.length > 24000 || !supportedDiagram(value.body)) throw new Error("Unsupported diagram");
    const { svg } = await mermaid.render(id, value.body);
    const parsed = new DOMParser().parseFromString(svg, "image/svg+xml").documentElement;
    if (parsed.localName !== "svg") throw new Error("Invalid SVG");
    const safe = copySVG(parsed, id + "-");
    if (!safe) throw new Error("Unsupported SVG");
    const width = Number(safe.getAttribute("viewBox")?.trim().split(/\s+/)[2]);
    if (Number.isFinite(width) && width > 0) {
      safe.setAttribute("width", Math.ceil(width));
      safe.removeAttribute("height");
    }
    return overflow(safe, "diagram");
  } catch {
    return code(value.source, true);
  } finally {
    // Mermaid can leave a temporary error diagram in the document.
    document.getElementById(id)?.remove();
    document.getElementById("d" + id)?.remove();
  }
}

function link(value) {
  const label = inlines(value.children);
  try {
    const url = new URL(value.destination);
    if (url.protocol === "https:" || url.protocol === "http:") {
      const anchor = element("a", label);
      anchor.href = url.href;
      return anchor;
    }
  } catch { /* Relative and malformed URLs retain their labels. */ }
  return element("span", label);
}

function inlines(values) {
  return values.map(value => {
    switch (value.kind) {
    case "text": return value.body;
    case "em": case "strong": case "s": return element(value.kind, inlines(value.children));
    case "link": return link(value);
    case "image": return element("span", inlines(value.children));
    case "code": return code(value.body, false);
    case "br": return element("br");
    case "space": return " ";
    case "math": return math(value, false);
    }
  });
}

async function blocks(values) {
  const nodes = [];
  for (const value of values) {
    switch (value.kind) {
    case "heading": nodes.push(element("h" + value.level, inlines(value.children))); break;
    case "paragraph": nodes.push(element("p", inlines(value.children))); break;
    case "quote": nodes.push(element("blockquote", await blocks(value.children))); break;
    case "alert": nodes.push(element("aside", [element("strong", [value.title]), ...await blocks(value.children)])); break;
    case "list": {
      const list = element(value.start == null ? "ul" : "ol");
      if (value.start != null) list.start = value.start;
      for (const item of value.items) {
        const content = await blocks(item.children);
        if (item.checked != null) {
          const marker = item.checked ? "☑ " : "☐ ";
          if (content[0]?.localName === "p") content[0].prepend(marker);
          else content.unshift(marker);
        }
        list.append(element("li", content));
      }
      nodes.push(list);
      break;
    }
    case "table": {
      const row = (cells, tag) => element("tr", cells.map((cell, index) => {
        const node = element(tag, inlines(cell));
        node.style.textAlign = value.alignments[index] || "";
        return node;
      }));
      nodes.push(overflow(element("table", [
        element("thead", [row(value.header, "th")]),
        element("tbody", value.rows.map(cells => row(cells, "td")))
      ])));
      break;
    }
    case "code": case "html": nodes.push(code(value.body, true)); break;
    case "rule": nodes.push(element("hr")); break;
    case "mermaid": nodes.push(await diagram(value)); break;
    case "display-math": nodes.push(math(value, true)); break;
    }
  }
  return nodes;
}

function reportHeight() {
  window.webkit?.messageHandlers.previewHeight.postMessage(Math.ceil(preview.getBoundingClientRect().height));
}
new ResizeObserver(reportHeight).observe(preview);

globalThis.renderVellumPreview = async (values, dark) => {
  document.documentElement.toggleAttribute("data-dark", dark);
  globalThis.mermaid?.initialize({
    startOnLoad: false, securityLevel: "strict", htmlLabels: false,
    maxTextSize: 24000, maxEdges: 200, suppressErrorRendering: true,
    theme: dark ? "dark" : "neutral"
  });
  preview.replaceChildren(...await blocks(values));
  reportHeight();
};
