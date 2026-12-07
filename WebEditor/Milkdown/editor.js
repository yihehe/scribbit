import { Crepe } from "@milkdown/crepe";
import {
  editorViewCtx,
  editorViewOptionsCtx,
  parserCtx,
  remarkCtx,
  remarkStringifyOptionsCtx,
  serializerCtx,
} from "@milkdown/kit/core";
import { Fragment, Slice } from "@milkdown/kit/prose/model";
import { Plugin, EditorState, Selection, NodeSelection, TextSelection } from "@milkdown/kit/prose/state";
import { undo, redo, undoDepth, redoDepth, closeHistory } from "@milkdown/kit/prose/history";
import { $prose, $view } from "@milkdown/kit/utils";
import { headingIdGenerator, textSchema, remarkLineBreak, imageSchema, insertImageInputRule } from "@milkdown/kit/preset/commonmark";
import { blockConfig } from "@milkdown/kit/plugin/block";
import { encodeWhitespace, whitespaceText, preservingSoftBreaks } from "./markdown-whitespace.js";
import { staticImageSchema, imagePreview, containsHTMLImage, imageAttributes, imageIdentities } from "./markdown-images.js";
import { createImageImport } from "./image-import.js";
import "@milkdown/crepe/theme/common/style.css";
import "@milkdown/crepe/theme/classic-dark.css";
import "./style.css";

const token = new URL(location.href).searchParams.get("token");
let generation = null,
  revision = 0,
  locked = true,
  loading = true,
  readOnly = false;
let crepe = null,
  pendingFlush = null,
  checkpointTimer = null;
let imagesEnabled = false, imageCapabilities = {};
// Managed sources are content hashes, so a measured size stays true for the
// life of the page. Reusing it lets a reopened note lay out exactly as it was
// before lazy images load again, which is what makes its scroll offset exact.
const imageGeometry = new Map();
let imageImport;
// One bounded, immutable, page-local slice. Clipboard data is only a lookup
// nonce, never authority for HTML paths, attributes or filesystem access.
let imageClipboard = null;
const imageClipboardType = "application/x-scribbit-image-copy";
const maxImportSource = 1024 * 1024,
  maxSource = 64 * 1024 * 1024,
  maxJSON = 2 * 1024 * 1024;
const bytes = (value) => new TextEncoder().encode(value).length;
const stable = (value) =>
  Array.isArray(value)
    ? value.map(stable)
    : value && typeof value === "object"
      ? Object.fromEntries(
          Object.entries(value)
            .sort(([a], [b]) => a.localeCompare(b))
            .map(([k, v]) => [k, stable(v)]),
        )
      : value;
const sameTree = (a, b) =>
  JSON.stringify(stable(a)) === JSON.stringify(stable(b));
const emptyParagraph = (node) =>
  node?.type === "paragraph" && !node.content?.length;
function layoutProjection(value, parent = null, index = 0) {
  if (Array.isArray(value))
    return value.map((entry) => layoutProjection(entry));
  if (!value || typeof value !== "object") return value;
  const result = Object.fromEntries(
    Object.entries(value).map(([k, v]) => [
      k,
      k === "content" && Array.isArray(v)
        ? v.map((child, childIndex) =>
            layoutProjection(child, value, childIndex),
          )
        : layoutProjection(v),
    ]),
  );
  // Spread changes Markdown spacing, not list text, nesting, order or checkbox state.
  if (
    ["bullet_list", "ordered_list", "list_item"].includes(result.type) &&
    result.attrs
  ) {
    result.attrs = { ...result.attrs };
    delete result.attrs.spread;
  }
  // Pinned Milkdown stores a rendered marker on each item, but Markdown's list
  // kind/start come from the containing list. Its public order-sync plugin does
  // not clear a lifted ordered item's stale marker under a bullet parent.
  // Derive ONLY recognized upstream marker metadata; never normalize checked,
  // list order, nesting/content, or arbitrary/custom attributes.
  if (
    result.type === "list_item" &&
    ["bullet_list", "ordered_list"].includes(parent?.type) &&
    ["bullet", "ordered"].includes(result.attrs?.listType) &&
    /^(?:•|\d+\.)$/.test(result.attrs?.label ?? "")
  ) {
    const ordered = parent.type === "ordered_list",
      order = parent.attrs?.order ?? 1;
    if (!ordered || (Number.isSafeInteger(order) && order >= 0)) {
      result.attrs.listType = ordered ? "ordered" : "bullet";
      result.attrs.label = ordered ? `${order + index}.` : "•";
    }
  }
  return result;
}
function exportDifference(document, reparsed) {
  let left = layoutProjection(document);
  const right = layoutProjection(reparsed);
  if (sameTree(left, right)) return null;
  // Pinned upstream docSchema explicitly omits ONE terminal empty typing area.
  // Never remove nested/list empty items, middle paragraphs or code whitespace.
  if (
    left.type === "doc" &&
    emptyParagraph(left.content?.at(-1)) &&
    left.content.length === (right.content?.length ?? 0) + 1
  )
    left = { ...left, content: left.content.slice(0, -1) };
  return firstDifference(left, right);
}
const safePathKeys = new Set([
  "type",
  "content",
  "attrs",
  "marks",
  "text",
  "order",
  "checked",
  "label",
  "listType",
  "level",
  "language",
  "href",
  "src",
  "alt",
  "title",
  "isInline",
  "align",
  "colspan",
  "rowspan",
  "colwidth",
  "id",
]);
function firstDifference(left, right, path = "$") {
  if (sameTree(left, right)) return null;
  if (Array.isArray(left) && Array.isArray(right)) {
    if (left.length !== right.length)
      return { category: "child-count", path: `${path}.length` };
    for (let i = 0; i < left.length; i++) {
      const difference = firstDifference(left[i], right[i], `${path}[${i}]`);
      if (difference) return difference;
    }
  } else if (
    left &&
    right &&
    typeof left === "object" &&
    typeof right === "object"
  ) {
    for (const key of new Set([...Object.keys(left), ...Object.keys(right)])) {
      const difference = firstDifference(
        left[key],
        right[key],
        `${path}.${safePathKeys.has(key) ? key : "field"}`,
      );
      if (difference) return difference;
    }
  }
  let category = path.endsWith(".text")
    ? "text"
    : path.includes(".attrs.")
      ? "attribute"
      : "structure";
  if (
    category === "text" &&
    typeof left === "string" &&
    typeof right === "string" &&
    left.replace(/[ \t]+$/g, "") === right.replace(/[ \t]+$/g, "")
  )
    category = "trailing-whitespace";
  return { category, path };
}
const sameExportDocument = (document, reparsed) =>
  !exportDifference(document, reparsed);
const isEmptyLineHTML = (node) =>
  node?.type === "html" && /^<br\s*\/?>$/i.test((node.value ?? "").trim());
function sameSourceSemantics(left, right) {
  if (sameTree(left, right)) return true;
  if (
    left.type === "root" &&
    left.children?.at(-1)?.type === "paragraph" &&
    !left.children.at(-1).children?.length
  )
    return sameTree({ ...left, children: left.children.slice(0, -1) }, right);
  return false;
}
const send = (type, payload = {}) =>
  window.webkit?.messageHandlers?.richEditor?.postMessage({
    type,
    token,
    generation,
    ...payload,
  });
const fail = (message) =>
  send("error", { message: String(message).slice(0, 1000) });
const view = () => crepe.editor.action((ctx) => ctx.get(editorViewCtx));
const parse = (source) =>
  crepe.editor.action((ctx) => ctx.get(parserCtx)(source));
function boundedDocumentJSON(document) {
  const doc = document.toJSON();
  // Match native validation before mutation, including small but deeply nested
  // documents. Root depth is zero on both sides of the bridge.
  const pending = [[doc, 0]];
  while (pending.length) {
    const [node, depth] = pending.pop();
    if (depth >= 100)
      throw new Error("Rich document exceeds its nesting limit.");
    for (const child of node.content ?? []) pending.push([child, depth + 1]);
  }
  if (bytes(JSON.stringify(doc)) > maxJSON)
    throw new Error(
      "Milkdown document exceeds its 2 MiB canonical JSON limit; draft retained.",
    );
  return doc;
}
const documentJSON = () => boundedDocumentJSON(view().state.doc);
function replaceDocument(value, position = null) {
  const v = view(),
    doc = v.state.schema.nodeFromJSON(value);
  doc.check();
  let state = EditorState.create({
    schema: v.state.schema,
    doc,
    plugins: v.state.plugins,
  });
  let selection = null;
  if (position) {
    // Settle Milkdown's appended typing-area paragraph and place the caret on
    // the state before the view sees it. Crepe list items capture the view's
    // selection when they mount and dispatch it again in a frame callback,
    // which a hidden page runs only once it is shown. Mounting them under the
    // final selection makes that late dispatch a no-op instead of a jump to
    // the start of the document.
    state = state.apply(state.tr.setMeta("addToHistory", false));
    selection = placedSelection(state.doc, position.selection);
    if (selection)
      state = state.apply(
        state.tr.setSelection(selection).setMeta("addToHistory", false),
      );
  }
  v.updateState(state);
  return selection;
}
function placedSelection(doc, json) {
  if (!json) return null;
  try {
    return Selection.fromJSON(doc, json);
  } catch {
    // A place that no longer fits falls back to the nearest caret.
    try {
      const anchor = json.anchor ?? json.pos;
      if (!Number.isSafeInteger(anchor)) return null;
      return Selection.near(
        doc.resolve(Math.max(0, Math.min(doc.content.size, anchor))),
        -1,
      );
    } catch {
      return null;
    }
  }
}
// The list items' late dispatch can only carry an anchor and a head, so it
// turns a selected node or a whole-document selection into a text range. This
// runs once in that same frame, after it, and puts the original selection back
// when nothing but that conversion happened in between.
function keepPlacedSelection(selection) {
  if (!selection || selection instanceof TextSelection) return;
  const v = view(),
    doc = v.state.doc,
    loaded = generation;
  requestAnimationFrame(() => {
    if (generation !== loaded || v.isDestroyed || v.state.doc !== doc) return;
    const now = v.state.selection;
    if (now.eq(selection)) return;
    if (!now.eq(TextSelection.between(selection.$anchor, selection.$head)))
      return;
    v.dispatch(
      v.state.tr.setSelection(selection).setMeta("addToHistory", false),
    );
  });
}
function lock(value) {
  locked = value;
  crepe?.setReadonly(locked || readOnly);
}
function sourceAST(source) {
  const root = crepe.editor.action((ctx) => ctx.get(remarkCtx).parse(source));
  const definitions = new Map(),
    usedDefinitions = new Set();
  function collect(node) {
    if (node.type === "definition") {
      if (definitions.has(node.identifier))
        throw new Error(
          "Duplicate reference definitions require the source editor.",
        );
      definitions.set(node.identifier, node);
    }
    if (node.type === "linkReference") usedDefinitions.add(node.identifier);
    for (const child of node.children ?? []) collect(child);
  }
  collect(root);
  function normalize(node) {
    if (Array.isArray(node))
      return node
        .filter(
          (n) => n?.type !== "definition" || !usedDefinitions.has(n.identifier),
        )
        .map(normalize);
    if (!node || typeof node !== "object") return node;
    if (isEmptyLineHTML(node)) return { type: "paragraph", children: [] };
    if (
      ["paragraph", "tableCell"].includes(node.type) &&
      node.children?.length === 1 &&
      isEmptyLineHTML(node.children[0])
    )
      return { type: node.type, children: [] };
    if (node.type === "linkReference") {
      const def = definitions.get(node.identifier);
      if (!def)
        throw new Error(
          "Unresolved reference link requires the native source editor.",
        );
      return normalize({
        type: "link",
        url: def.url,
        title: def.title ?? null,
        children: node.children,
      });
    }
    return Object.fromEntries(
      Object.entries(node)
        .filter(([key]) => !["position", "spread"].includes(key))
        .map(([key, value]) => [key, normalize(value)]),
    );
  }
  return normalize(root);
}
function rejectUnsupportedSource(source) {
  if (
    /\r(?!\n)/.test(source) ||
    (source.includes("\r\n") && /(?<!\r)\n/.test(source))
  )
    throw new Error(
      "Mixed or legacy line endings remain in the native source editor.",
    );
  if (
    /^(---|\+\+\+)\r?\n/.test(source) &&
    /^---\s*$|^\+\+\+\s*$/m.test(source.split("\n").slice(1).join("\n"))
  )
    throw new Error(
      "Possible frontmatter is preserved in the native source editor.",
    );
  const ast = crepe.editor.action((ctx) => ctx.get(remarkCtx).parse(source));
  function visit(node, parent = null) {
    if (node.type === "imageReference") throw new Error("Reference-style images remain in Source.");
    if (node.type === "image") {
      if (!imagesEnabled) throw new Error("Notes containing images open in Source because image support is disabled.");
      imageAttributes({src: node.url, alt: node.alt ?? "", title: node.title ?? ""});
    }
    const emptyPlaceholder =
      isEmptyLineHTML(node) &&
      (["root", "listItem", "blockquote"].includes(parent?.type) ||
        (["paragraph", "tableCell"].includes(parent?.type) &&
          parent.children.length === 1));
    if (
      !emptyPlaceholder &&
      [
        "html",
        "yaml",
        "toml",
        "footnoteDefinition",
        "footnoteReference",
        "mdxJsxFlowElement",
        "mdxjsEsm",
      ].includes(node.type)
    )
      throw new Error(
        "This source construct is not enabled in Milkdown; the native source editor preserves it.",
      );
    for (const child of node.children ?? []) visit(child, node);
  }
  visit(ast);
}
function supportedDocument(doc) {
  doc.descendants((node) => {
    if (node.type.name === "image" && imagesEnabled) { imageAttributes(node.attrs); return; }
    if (["image", "image-block", "html"].includes(node.type.name))
      throw new Error(
        "Image/HTML insertion is not enabled. Your draft is retained; Undo or use source mode.",
      );
  });
}
function safeImport(source) {
  if (bytes(source) > maxImportSource)
    throw new Error(
      "Files larger than 1 MiB open in the native source editor.",
    );
  rejectUnsupportedSource(source);
  const parsed = parse(source);
  const document = boundedDocumentJSON(parsed);
  supportedDocument(parsed);
  const serialized = crepe.editor.action((ctx) =>
    ctx.get(serializerCtx)(parsed),
  );
  if (!sameExportDocument(parsed.toJSON(), parse(serialized).toJSON()))
    throw new Error(
      "Milkdown cannot preserve this document structure on roundtrip; using source mode.",
    );
  if (!sameSourceSemantics(sourceAST(source), sourceAST(serialized)))
    throw new Error(
      "The source contains unsupported Markdown semantics; using native source mode.",
    );
  return document;
}
function currentSnapshot(committed) {
  if (imageImport?.pending()) throw new Error("Finish or cancel image import before saving, closing or copying.");
  const document = documentJSON();
  const unchanged =
    committed?.generation === generation &&
    sameTree(document, committed.document);
  let source;
  if (!unchanged) {
    supportedDocument(view().state.doc);
    source = crepe.getMarkdown();
    if (bytes(source) > maxSource)
      throw new Error(
        "Edited Markdown exceeds the 64 MiB file limit; draft retained.",
      );
    const reparsed = parse(source).toJSON();
    const difference = exportDifference(document, reparsed);
    if (difference)
      throw new Error(
        `This rich edit cannot currently be represented as Markdown without changing structure (${difference.category} at ${difference.path.slice(0, 180)}). No file was written; your draft is still here. ${
          difference.category === "trailing-whitespace"
            ? "Remove the trailing spaces/indentation or Undo the last edit."
            : "Continue editing or Undo the last edit."
        }`,
      );
  }
  return {
    ...(unchanged ? {} : { source }),
    document,
    revision,
    ...currentPosition(),
  };
}
// Where the user is: ProseMirror's own selection JSON (caret, range, node or
// table cells, with direction) and the page offset. Both describe only this
// exact document; native decides whether a later import may reuse them.
const currentPosition = () => ({
  selection: view().state.selection.toJSON(),
  scroll: window.scrollY,
});
// Runs inside load, before native is told the document is ready and long before
// the panel is shown: scrolling forces layout, so the first visible frame is
// already in place. Never defer this to a frame callback, which a hidden page
// does not run until it is on screen.
function restoreScroll(position) {
  const scroll = position?.scroll;
  window.scrollTo(0, Number.isFinite(scroll) && scroll > 0 ? scroll : 0);
}
function completeFlush() {
  if (!pendingFlush || view().composing) return;
  const { id, inspection, committed } = pendingFlush;
  pendingFlush = null;
  if (imageImport?.pending()) {
    send("flushError", {id, message:"Finish or cancel image import before saving, closing or copying."});
    return;
  }
  lock(true);
  try {
    send("snapshot", {
      id,
      ...(inspection
        ? { revision, document: documentJSON() }
        : currentSnapshot(committed)),
    });
  } catch (error) {
    send("flushError", { id, message: error.message });
    lock(false);
  }
}
function admitTransaction(tr) {
  if (!tr.docChanged || loading) return true;
  if (locked || readOnly) return false;
  try {
    supportedDocument(tr.doc);
    if (imageImport && !imageImport.admit(tr)) return false;
  } catch (error) {
    fail(error.message + " Nothing was inserted.");
    return false;
  }
  try {
    boundedDocumentJSON(tr.doc);
  } catch {
    fail("This edit exceeds the rich editor's size or nesting limit. Switch to Source and try again. Nothing was inserted.");
    return false;
  }
  // Image attrs/marks/imports must be saveable BEFORE mutation, not merely retained as
  // an unsaveable draft. Ordinary typing does not serialize on each keystroke.
  if (imagesEnabled) {
    const signature = doc => { const attrs=[];doc.descendants(node=>{if(node.type.name==='image')attrs.push([node.attrs,node.marks.map(mark=>mark.toJSON())]);});return JSON.stringify(attrs); };
    if (signature(view().state.doc) !== signature(tr.doc)) {
      try {
        const source=crepe.editor.action(ctx=>ctx.get(serializerCtx)(tr.doc));
        if (!sameExportDocument(tr.doc.toJSON(),parse(source).toJSON())) throw new Error('Image edit cannot preserve its Markdown semantics.');
      } catch (error) {
        fail(error.message + ' Nothing was inserted or changed.'); return false;
      }
    }
  }
  return true;
}
const integration = $prose(
  () =>
    new Plugin({
      filterTransaction: admitTransaction,
      view: () => ({
        update(next, previous) {
          if (loading || next.state.doc.eq(previous.doc)) return;
          revision++;
          send("changed", {
            revision,
            canUndo: undoDepth(next.state) > 0,
            canRedo: redoDepth(next.state) > 0,
          });
          clearTimeout(checkpointTimer);
          const expected = generation;
          checkpointTimer = setTimeout(() => {
            checkpointTimer = null;
            if (generation !== expected) return;
            try {
              send("checkpoint", { revision, document: documentJSON() });
            } catch (error) {
              fail(error.message);
            }
          }, 80);
        },
      }),
      props: {
        handleDOMEvents: {
          compositionend: () => {
            if (pendingFlush) setTimeout(completeFlush, 30);
            return false;
          },
        },
      },
    }),
);
function copyManagedImages(v, event) {
  if (!imagesEnabled || !event.clipboardData || v.state.selection.empty) return false;
  const selected = v.state.selection.content();
  if (!imageIdentities(selected.content).size) return false;
  try {
    if (imageImport.pending()) throw new Error("Finish or cancel image import before copying.");
    if (bytes(JSON.stringify(selected.toJSON())) > maxJSON) throw new Error("Copied content exceeds the rich document limit.");
    const copied = v.serializeForClipboard(selected);
    const nonce = Array.from(crypto.getRandomValues(new Uint8Array(32)),value=>value.toString(16).padStart(2,"0")).join("");
    copied.dom.setAttribute("data-scribbit-image-copy",nonce);
    event.clipboardData.clearData();
    event.clipboardData.setData("text/html",copied.dom.outerHTML);
    event.clipboardData.setData("text/plain",copied.text);
    // HTML nonce fallback survives clipboard transports that discard custom
    // MIME. Both resolve only the retained Slice, never the supplied HTML.
    try {event.clipboardData.setData(imageClipboardType,nonce);} catch {}
    imageClipboard = {nonce,generation,slice:copied.slice};
    event.preventDefault();
  } catch (error) { event.preventDefault(); fail(error.message); }
  return true;
}
function sameNoteImageSlice(clipboard) {
  if (!imageClipboard || imageClipboard.generation !== generation) return null;
  let nonce = clipboard?.getData(imageClipboardType);
  if (!nonce) {
    const template=document.createElement("template");
    template.innerHTML=clipboard?.getData("text/html") ?? "";
    nonce=template.content.querySelector("[data-scribbit-image-copy]")?.getAttribute("data-scribbit-image-copy");
  }
  return nonce === imageClipboard.nonce ? imageClipboard.slice : null;
}
function handlePaste(_view, event, parsedSlice) {
  if (locked || readOnly) return true;
  const clipboard = event.clipboardData;
  const ownSlice = imagesEnabled && sameNoteImageSlice(clipboard);
  if (ownSlice) {
    event.preventDefault();
    imageImport.start(null,ownSlice);
    return true;
  }
  // A user-triggered paste can expose its file via DataTransferItem even when
  // FileList is empty. Do not inspect HTML first or resolve its image URLs:
  // only actual event-owned Files enter the bounded native import pipeline.
  const files = clipboard?.files?.length
    ? Array.from(clipboard.files)
    : Array.from(clipboard?.items ?? [])
      .filter(item => item.kind === "file")
      .map(item => item.getAsFile());
  if (files.length) {
    event.preventDefault();
    if (!imagesEnabled) fail("Image paste is not supported while image support is disabled.");
    else if (files.length !== 1) fail("Paste one static image at a time. Nothing was inserted.");
    else if (!files[0]) fail("The pasted image file is unavailable. Use Choose Image instead. Nothing was inserted.");
    else imageImport.start(files[0]);
    return true;
  }
  if (containsHTMLImage(event.clipboardData?.getData("text/html") ?? "")) {
    event.preventDefault();
    fail("Image-rich HTML paste is not supported. Use Choose Image or paste one image file. Nothing was inserted.");
    return true;
  }
  // ProseMirror has already parsed clipboard HTML through the editor schema
  // and upstream transforms. Preserve that slice instead of flattening it.
  // Code blocks still use literal plain text, and unsupported image/HTML nodes
  // remain rejected before any insertion.
  if (
    event.clipboardData?.getData("text/html") &&
    !_view.state.selection.$from.parent.type.spec.code &&
    parsedSlice
  ) {
    event.preventDefault();
    try {
      supportedDocument(parsedSlice.content);
      _view.dispatch(_view.state.tr.replaceSelection(parsedSlice).scrollIntoView());
    } catch {
      fail("This clipboard content is not supported. Nothing was inserted.");
    }
    return true;
  }
  const text = event.clipboardData?.getData("text/plain");
  if (text != null) {
    event.preventDefault();
    const v = view(),
      normalized = text.replace(/\r\n?/g, "\n");
    if (
      v.state.selection.$from.parent.type.name === "code_block" ||
      !normalized.includes("\n")
    )
      v.dispatch(v.state.tr.insertText(normalized));
    else {
      const paragraphs = normalized
        .split("\n")
        .map((line) =>
          v.state.schema.nodes.paragraph.create(
            null,
            line ? v.state.schema.text(line) : null,
          ),
        );
      v.dispatch(
        v.state.tr.replaceSelection(
          new Slice(Fragment.fromArray(paragraphs), 1, 1),
        ),
      );
    }
    return true;
  }
  return true;
}
function setImagePreviews(previews) {
  imageCapabilities = previews;
  window.dispatchEvent(new Event("scribbit-image-previews"));
}
function editorImageView(node) {
  let current = node, offscreen = false, geometry = imageGeometry.get(node.attrs.src) ?? null;
  const dom = document.createElement("span");
  dom.className = "scribbit-image-view";
  dom.contentEditable = "false";
  dom.draggable = false;
  // Never expose native capability URLs through WebKit's image-address menu or
  // selected-node dragging. Ordinary selection copy still uses schema HTML.
  dom.addEventListener("contextmenu",event=>event.preventDefault());
  dom.addEventListener("dragstart",event=>event.preventDefault());
  const appendRetry = () => {
    if (dom.querySelector("button")) return;
    const retry = document.createElement("button");
    retry.type = "button"; retry.textContent = "Authorize / Retry image";
    retry.addEventListener("click", event => { event.preventDefault(); send("imagePermission"); });
    dom.append(retry);
  };
  dom.addEventListener("error", event => { if (event.target.tagName === "IMG") appendRetry(); }, true);
  const deferred = () => {
    const box=document.createElement("span");box.className="scribbit-image deferred";
    box.setAttribute("role","img");box.setAttribute("aria-label",current.attrs.alt || "Image");
    box.style.display="block";box.style.width=geometry.width+"px";box.style.maxWidth="100%";
    box.style.aspectRatio=`${geometry.width} / ${geometry.height}`;
    dom.replaceChildren(box);
  };
  const releasePreview = () => {
    const image=dom.querySelector(".scribbit-image img");
    if (!image?.complete || !image.naturalWidth || !image.naturalHeight) return;
    geometry={width:image.naturalWidth,height:image.naturalHeight};
    image.removeAttribute("src");deferred();
  };
  dom.addEventListener("load",event=>{
    if(event.target.tagName==='IMG' && event.target.naturalWidth && event.target.naturalHeight) {
      geometry={width:event.target.naturalWidth,height:event.target.naturalHeight};
      // Bounded: a page that somehow sees this many images starts over.
      if(imageGeometry.size >= 4096)imageGeometry.clear();
      imageGeometry.set(current.attrs.src,geometry);
      if(offscreen)releasePreview();
    }
  },true);
  const refresh = () => {
    if (offscreen && geometry && imageCapabilities[current.attrs.src]) { deferred(); return; }
    const preview = imagePreview(current, imageCapabilities[current.attrs.src]);
    const image=preview.dom.querySelector("img");
    if(image && geometry){image.width=geometry.width;image.height=geometry.height;}
    dom.replaceChildren(preview.dom);
    if (!imageCapabilities[current.attrs.src] || preview.dom.classList.contains("unavailable")) {
      appendRetry();
    }
  };
  refresh();
  window.addEventListener("scribbit-image-previews", refresh);
  const observer=typeof IntersectionObserver === "undefined" ? null : new IntersectionObserver(entries=>{
    for(const entry of entries) {
      if(entry.target!==dom)continue;
      const wasOffscreen=offscreen;offscreen=!entry.isIntersecting;
      if(offscreen)releasePreview();else if(wasOffscreen)refresh();
    }
  },{rootMargin:"200px 0px"});
  observer?.observe(dom);
  return {dom, ignoreMutation: () => true, stopEvent: event => event.type === "dragstart" || !!event.target.closest?.("button"),
    selectNode(){dom.classList.add("ProseMirror-selectednode");dom.draggable=false;},
    deselectNode(){dom.classList.remove("ProseMirror-selectednode");dom.draggable=false;},
    update(next) { if (next.type.name !== "image") return false; if(next.attrs.src!==current.attrs.src)geometry=imageGeometry.get(next.attrs.src) ?? null; current = next; refresh(); return true; },
    destroy() { observer?.disconnect(); window.removeEventListener("scribbit-image-previews", refresh); }};
}
function analyzeImages(source) {
  if (bytes(source) > maxSource) throw new Error("Source exceeds the 64 MiB copy-analysis bound.");
  const ast = crepe.editor.action(ctx => ctx.get(remarkCtx).parse(source));
  const pending = [[ast,0]], references = new Set();
  let count = 0, unknown = false;
  while (pending.length) {
    const [node,depth] = pending.pop();
    if (++count > 250000 || depth >= 100) throw new Error("Source is too complex for safe image-copy analysis.");
    if (node.type === "imageReference") throw new Error("Reference-style images require Source and cannot be copied portably yet.");
    if (node.type === "image") {
      imageAttributes({src:node.url,alt:node.alt ?? "",title:node.title ?? ""}); references.add(node.url);
    }
    if (["html","yaml","toml","mdxJsxFlowElement","mdxjsEsm"].includes(node.type)) {
      if (node.type === "html" && containsHTMLImage(node.value ?? "")) throw new Error("HTML images cannot be copied portably.");
      // Do not call CSS backgrounds, media attributes or opaque extensions
      // image-free merely because no standard image node was produced. Only
      // the existing exact empty-line <br> placeholder is known resource-free.
      if (!(node.type === "html" && isEmptyLineHTML(node))) unknown = true;
    }
    for (const child of node.children ?? []) pending.push([child,depth+1]);
  }
  if (unknown) throw new Error("Unsupported source constructs prevent trustworthy image-copy analysis. No portable copy was written.");
  return [...references];
}
window.scribbit = {
  analyzeImages,
  beginImageImport() { return imageImport.start(); },
  imagePreflight(payload) { if (payload.generation === generation) return imageImport.preflight(payload); return false; },
  imageComplete(payload) {
    if (payload.generation !== generation || imageImport.id() !== payload.id) return false;
    const inserted = imageImport.complete(payload);
    if (inserted) setImagePreviews(payload.previews ?? imageCapabilities);
    return inserted;
  },
  imageFailed(payload) {
    if (payload.generation !== generation || imageImport.id() !== payload.id) return false;
    imageImport.cancel(false); if (payload.message) fail(payload.message); return true;
  },
  cancelImageImport() { return imageImport.cancel(); },
  imagePreviews(payload) { if (payload.generation === generation) setImagePreviews(payload.previews); },
  selectedImage() {
    if (imageImport.pending()) throw new Error("Finish or cancel image import first.");
    const v = view(), node = v.state.selection.node;
    if (node?.type.name !== "image") throw new Error("Select an image first.");
    return {position:v.state.selection.from,attrs:node.attrs,revision};
  },
  describeImage(payload) {
    const v = view(), node = v.state.doc.nodeAt(payload.position);
    if (locked || readOnly || revision !== payload.revision || node?.type.name !== "image" || !sameTree(node.attrs,payload.attrs)) return false;
    const attrs = {...node.attrs, alt:payload.alt}; imageAttributes(attrs);
    const tr=closeHistory(v.state.tr.setNodeMarkup(payload.position,undefined,attrs));
    v.dispatch(tr);
    if (!sameTree(v.state.doc.nodeAt(payload.position)?.attrs,attrs)) return false;
    v.dispatch(closeHistory(v.state.tr)); return true;
  },
  load(payload) {
    imageImport?.cancel(false);
    imageClipboard = null;
    loading = true;
    generation = payload.generation;
    imagesEnabled = payload.imagesEnabled === true;
    setImagePreviews(payload.previews ?? {});
    pendingFlush = null;
    clearTimeout(checkpointTimer);
    lock(true);
    try {
      const doc = safeImport(payload.source);
      // The document, Milkdown's settled typing area and the remembered
      // selection reach the view as one state. A later focus/selection event
      // must not turn a read-only open into a synthetic source edit.
      const placed = replaceDocument(doc, payload.position ?? {});
      const settledView = view();
      settledView.dispatch(settledView.state.tr.setMeta("addToHistory", false));
      revision = 0;
      readOnly = payload.readOnly;
      keepPlacedSelection(placed);
      restoreScroll(payload.position);
      loading = false;
      lock(false);
      send("loaded", { accepted: true, revision, document: documentJSON() });
    } catch (error) {
      loading = false;
      send("loaded", { accepted: false, reason: error.message });
    }
  },
  flush(id, inspection = false, committed = null) {
    if (pendingFlush) {
      send("flushError", { id, message: "A flush is already pending." });
      return;
    }
    pendingFlush = { id, inspection, committed };
    if (view().composing) {
      view().dom.blur();
      return;
    }
    completeFlush();
  },
  unlock() {
    pendingFlush = null;
    lock(false);
  },
  focus() {
    if (!locked && !readOnly) view().focus();
  },
  undo() {
    if (imageImport?.cancel()) return;
    if (!locked && !readOnly) {
      const v = view();
      undo(v.state, v.dispatch);
    }
  },
  redo() {
    if (imageImport?.cancel()) return;
    if (!locked && !readOnly) {
      const v = view();
      redo(v.state, v.dispatch);
    }
  },
  readOnly(value) {
    readOnly = value;
    lock(locked);
  },
  clear(expected) {
    if (generation !== expected) return;
    imageImport?.cancel(false);
    imageClipboard = null;
    generation = null;
    imageCapabilities = {};
    pendingFlush = null;
    clearTimeout(checkpointTimer);
    loading = true;
    lock(true);
    view().dom.blur();
    replaceDocument({ type: "doc", content: [{ type: "paragraph" }] });
  },
  restore(payload) {
    imageImport?.cancel(false);
    imageClipboard = null;
    loading = true;
    generation = payload.generation;
    imagesEnabled = payload.imagesEnabled === true;
    setImagePreviews(payload.previews ?? {});
    replaceDocument(payload.document);
    revision = payload.revision;
    loading = false;
    lock(false);
    send("restored", { revision });
  },
};
async function boot() {
  crepe = new Crepe({
    root: "#editor",
    defaultValue: "",
    features: {
      [Crepe.Feature.Latex]: false,
      [Crepe.Feature.AI]: false,
      [Crepe.Feature.TopBar]: false,
      [Crepe.Feature.Toolbar]: false,
      [Crepe.Feature.ImageBlock]: false,
      [Crepe.Feature.Placeholder]: false,
    },
  });
  // Public schema/remark extensions only. Disable the image typing input rule:
  // unsupported image attrs must not swallow the final typed character when a
  // filtered rule transaction is rejected. Chooser/paste and Source import own
  // explicit images; upstream commands/serializer and other typing rules remain.
  await crepe.editor.remove([textSchema, ...remarkLineBreak, imageSchema, insertImageInputRule]);
  crepe.editor.use([whitespaceText, ...preservingSoftBreaks, staticImageSchema]);
  crepe.editor.config((ctx) => {
    // Normal text retains upstream Markdown escaping. The serializer-only
    // whitespace leaf emits bounded character references, never arbitrary HTML.
    ctx.update(remarkStringifyOptionsCtx, (options) => ({
      ...options,
      handlers: {
        ...options.handlers,
        text: (node, _parent, state, info) => state.safe(node.value, info),
        scribbitWhitespace: encodeWhitespace,
      },
    }));
    // Crepe's BlockEdit also supplies slash commands, so keep that feature.
    // Override its earlier default target filter through the public block API;
    // no eligible block means the floating grip/add handle never activates.
    ctx.update(blockConfig.key, (config) => ({
      ...config,
      filterNodes: () => false,
    }));
    // Derived DOM ids are not Markdown content. Disable the upstream decoration
    // publicly instead of relaxing the document's attribute-equivalence guard.
    ctx.set(headingIdGenerator.key, () => "");
    ctx.update(editorViewOptionsCtx, (options) => ({
      ...options,
      // Leave ProseMirror's rich HTML serialization intact. Plain-text-only
      // destinations receive readable text, not Milkdown's Markdown fallback.
      clipboardTextSerializer: (slice) =>
        slice.content.textBetween(0, slice.content.size, "\n", (node) =>
          node.type.name === "image"
            ? node.attrs.alt || "[Image]"
            : node.type.spec.leafText?.(node) ?? ""),
      handleDOMEvents: {
        ...options.handleDOMEvents,
        copy: copyManagedImages,
        // ProseMirror's default cut omits the same-note nonce, so its paste
        // would be refused as image-rich HTML. Copy through the retained Slice,
        // then delete the selection only if that copy succeeded.
        cut: (v, event) => {
          const previous = imageClipboard;
          if (!copyManagedImages(v, event)) return false;
          if (imageClipboard !== previous && !locked && !readOnly)
            v.dispatch(v.state.tr.deleteSelection().scrollIntoView().setMeta("uiEvent", "cut"));
          return true;
        },
      },
      handlePaste,
      handleDrop: (_view, event) => {
        event.preventDefault();
        fail("File/image drops are not enabled.");
        return true;
      },
    }));
  });
  imageImport = createImageImport({view,send,fail,enabled:()=>imagesEnabled,editable:()=>!locked && !readOnly});
  crepe.editor.use($prose(() => imageImport.plugin));
  crepe.editor.use(integration);
  crepe.editor.use($view(staticImageSchema.node, () => editorImageView));
  await crepe.create();
  lock(true);
  if (new URL(location.href).searchParams.has("test"))
    window.milkdownTest = {
      crepe,
      view,
      parse,
      safeImport,
      currentSnapshot,
      sourceAST,
      sameTree,
      documentJSON,
      sameExportDocument,
      exportDifference,
      boundedDocumentJSON,
      admitTransaction,
      imagePreview,
      imageImport,
      NodeSelection,
      analyzeImages,
    };
  send("ready");
}
boot().catch((error) => fail(error.message));
