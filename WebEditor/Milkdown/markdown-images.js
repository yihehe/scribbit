import { imageSchema } from "@milkdown/kit/preset/commonmark";

// Extend only public schema hooks; keep upstream Markdown attrs and serializers.
export const staticImageSchema = imageSchema.extendSchema((previous) => (ctx) => ({
  ...previous(ctx),
  draggable: false,
  parseDOM: [{
    tag: "img[src]",
    getAttrs: (dom) => ({
      src: dom.getAttribute("src") ?? "",
      alt: dom.getAttribute("alt") ?? "",
      title: dom.getAttribute("title") ?? "",
    }),
  }],
}));

// Presentation only, NEVER document attrs or clipboard HTML. Native must mint
// and revoke opaque capabilities for the current authorized note generation.
export function imagePreview(node, capability = null) {
  const dom = document.createElement("span");
  dom.className = "scribbit-image";
  dom.contentEditable = "false";
  dom.draggable = false;
  dom.setAttribute("role", "img");
  const available = capability && /^scribbit-asset:\/\/preview\/[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$/u.test(capability);
  const unavailableLabel = node.attrs.alt ? `Image unavailable: ${node.attrs.alt}` : "Image unavailable";
  dom.setAttribute("aria-label", available ? node.attrs.alt || "Image" : unavailableLabel);
  if (available) {
    const image = document.createElement("img");
    image.alt = node.attrs.alt;
    image.title = node.attrs.title;
    image.draggable = false;
    image.loading = "lazy";
    image.src = capability;
    image.addEventListener("error", () => {
      dom.classList.add("unavailable");
      dom.setAttribute("aria-label", unavailableLabel);
      dom.textContent = node.attrs.alt || "Image unavailable";
    }, { once: true });
    dom.append(image);
  } else {
    dom.classList.add("unavailable");
    dom.textContent = node.attrs.alt || "Image unavailable";
  }
  return { dom, stopEvent: () => false, ignoreMutation: () => true };
}

// A schema may discard img without src before handlePaste. Reject the whole
// HTML paste rather than silently inserting only its surviving text.
export function containsHTMLImage(html) {
  // Template content is inert and is never attached. Do not instantiate image
  // elements in the live editor merely to decide whether paste is supported.
  const template = document.createElement("template");
  template.innerHTML = html;
  const pending = [template.content];
  let visited = 0;
  while (pending.length) {
    const fragment = pending.pop();
    // Fail closed rather than recurse through adversarial inert nesting.
    if (++visited > 100 || fragment.querySelector("img, picture, svg, image")) return true;
    for (const nested of fragment.querySelectorAll("template")) pending.push(nested.content);
  }
  return false;
}

export function imageAttributes(attrs) {
  if (!attrs || Object.keys(attrs).some(key => !["src", "alt", "title"].includes(key)) ||
      !["src", "alt", "title"].every(key => typeof attrs[key] === "string"))
    throw new Error("Malformed image attributes.");
  const bytes = value => new TextEncoder().encode(value).length;
  if (bytes(attrs.src) > 2048 || bytes(attrs.alt) > 8192 || bytes(attrs.title) > 8192)
    throw new Error("Image attributes exceed their bounds.");
  const parts = attrs.src.split("/");
  if (parts.length !== 2 || /[:?#\\\x00-\x1f\x7f]/u.test(parts[0]) || !/^[a-f0-9]{64}\.png$/u.test(parts[1]))
    throw new Error("Only managed relative PNG image references are supported.");
  let root;
  try { root = decodeURIComponent(parts[0]); } catch { throw new Error("Invalid image path encoding."); }
  if (!root.endsWith(".assets") || root === ".assets" || bytes(root) > 255 || /[/\\\x00-\x1f\x7f]/u.test(root))
    throw new Error("Unsafe image sidecar path.");
  return { ...attrs, identity: root + "/" + parts[1] };
}
export function imageIdentities(doc) {
  const result = new Set();
  doc.descendants(node => { if (node.type.name === "image") result.add(imageAttributes(node.attrs).identity); });
  return result;
}
