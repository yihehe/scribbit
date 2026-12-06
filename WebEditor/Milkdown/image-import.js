import { Plugin, PluginKey } from "@milkdown/kit/prose/state";
import { Decoration, DecorationSet } from "@milkdown/kit/prose/view";
import { closeHistory } from "@milkdown/kit/prose/history";
import { imageAttributes, imageIdentities } from "./markdown-images.js";

// Pending intent is plugin state, never a document node or serialized snapshot.
export function createImageImport({ view, send, fail, enabled, editable }) {
  const key = new PluginKey("scribbit-image-import");
  let file = null, reader = null, requestID = null;
  const current = () => key.getState(view().state);
  function release(id) {
    if (requestID !== id) return;
    requestID = null; file = null;
    const previous = reader; reader = null;
    if (previous?.readyState === 1) previous.abort();
  }
  function notifyCancel(id) { release(id); send("imageCancel", { id }); }
  function cancel(notify = true) {
    const pending = current();
    if (!pending) return false;
    view().dispatch(view().state.tr.setMeta(key, { clear: true }));
    if (notify) notifyCancel(pending.id); else release(pending.id);
    return true;
  }
  const plugin = new Plugin({
    key,
    state: {
      init: () => null,
      apply(tr, pending) {
        const meta = tr.getMeta(key);
        if (meta?.clear) return null;
        if (meta?.start) return meta.start;
        if (!pending || !tr.docChanged) return pending;
        const from = tr.mapping.mapResult(pending.from, 1);
        const to = tr.mapping.mapResult(pending.to, pending.from === pending.to ? 1 : -1);
        if (from.deleted || to.deleted || from.pos > to.pos ||
            !tr.doc.slice(from.pos, to.pos).eq(pending.target)) {
          queueMicrotask(() => notifyCancel(pending.id));
          return null;
        }
        return { ...pending, from: from.pos, to: to.pos };
      },
    },
    props: {
      decorations(state) {
        const pending = key.getState(state);
        if (!pending) return null;
        const indicator = Decoration.widget(pending.from, () => {
          const dom = document.createElement("span");
          dom.className = "scribbit-image-pending";
          dom.contentEditable = "false";
          dom.setAttribute("role", "status");
          dom.textContent = "Importing image… ";
          const button = document.createElement("button");
          button.type = "button"; button.textContent = "Cancel";
          button.addEventListener("click", event => { event.preventDefault(); cancel(); });
          dom.append(button);
          return dom;
        }, { side: -1, key: pending.id, stopEvent: () => true });
        return DecorationSet.create(state.doc, [indicator]);
      },
      handleKeyDown(_view, event) {
        if (current() && ((event.key.toLowerCase() === "z" && (event.metaKey || event.ctrlKey)) || event.key === "Escape")) {
          event.preventDefault(); cancel(); return true;
        }
        return false;
      },
      handleDOMEvents: {
        beforeinput(_view, event) {
          if (current() && ["historyUndo", "historyRedo"].includes(event.inputType)) {
            event.preventDefault(); cancel(); return true;
          }
          return false;
        },
      },
    },
  });
  function start(input = null, clipboardSlice = null) {
    if (!enabled() || !editable()) { fail("Image insertion requires supported editable rich Markdown."); return null; }
    if (current()) { fail("Finish or cancel the current image import first."); return null; }
    if (input && (!Number.isSafeInteger(input.size) || input.size <= 0 || input.size > 16 * 1024 * 1024 ||
        (input.type && !["image/png", "image/jpeg", "image/tiff"].includes(input.type)))) {
      fail("Image paste is not supported for this file. Choose one static PNG, JPEG or TIFF of at most 16 MiB."); return null;
    }
    const v = view();
    if (v.composing) { fail("Finish text composition before inserting an image."); return null; }
    if (v.state.selection.$from.parent.type.spec.code || v.state.selection.$to.parent.type.spec.code) {
      fail("Move the insertion target outside the code block before inserting an image."); return null;
    }
    // A retained same-note Slice may hold images cut or deleted since copying.
    // Native verifies each referenced file under this note's existing grant.
    // getRandomValues is public even where custom schemes are not considered a
    // secure context for crypto.randomUUID. No private WebKit configuration.
    const random = crypto.getRandomValues(new Uint8Array(16));
    random[6] = (random[6] & 15) | 64; random[8] = (random[8] & 63) | 128;
    const hex = Array.from(random, value => value.toString(16).padStart(2,"0")).join("");
    const id = `${hex.slice(0,8)}-${hex.slice(8,12)}-${hex.slice(12,16)}-${hex.slice(16,20)}-${hex.slice(20)}`;
    file = input; requestID = id;
    const { from, to } = v.state.selection;
    v.dispatch(v.state.tr.setMeta(key, { start: { id, from, to, target: v.state.doc.slice(from, to), clipboardSlice } }));
    const references = new Set();
    clipboardSlice?.content.descendants(node => { if (node.type.name === "image") references.add(node.attrs.src); });
    send("imagePreflight", { id, origin: clipboardSlice ? "sameNote" : input ? "paste" : "chooser", document: v.state.doc.toJSON(), ...(clipboardSlice ? {references:[...references]} : {}) });
    return id;
  }
  function preflight(payload) {
    if (current()?.id !== payload.id) return false;
    if (!payload.accepted) { cancel(false); if (payload.message) fail(payload.message); return false; }
    if (!file) return true; // Native chooser does not bridge image bytes.
    const input = file, id = payload.id;
    reader = new FileReader();
    reader.onerror = () => { if (current()?.id === id) { cancel(); fail("Cannot read the pasted image. Nothing was inserted."); } };
    reader.onload = () => {
      if (current()?.id !== id) return;
      const result = String(reader.result), comma = result.indexOf(",");
      reader = null; file = null;
      if (comma < 0 || !result.slice(0, comma).endsWith(";base64")) { cancel(); fail("Invalid pasted image encoding."); return; }
      send("imageBytes", { id, bytes: result.slice(comma + 1), encodedSize: input.size, document: view().state.doc.toJSON() });
    };
    reader.readAsDataURL(input);
    return true;
  }
  function complete(payload) {
    const pending = current();
    if (!pending || pending.id !== payload.id) return false;
    if (!editable()) { cancel(); return false; }
    try {
      if (pending.clipboardSlice) {
        const v = view();
        const tr = closeHistory(v.state.tr.replaceRange(pending.from, pending.to, pending.clipboardSlice).setMeta(key, {clear:true}));
        v.dispatch(tr);
        if (current()?.id === pending.id) { cancel(); return false; }
        v.dispatch(closeHistory(v.state.tr));
        release(pending.id);
        return true;
      }
      const attrs = imageAttributes({ src: payload.source, alt: payload.alt ?? "", title: payload.title ?? "" });
      const v = view();
      if (!v.state.doc.slice(pending.from, pending.to).eq(pending.target)) { cancel(); return false; }
      const identities = imageIdentities(v.state.doc);
      identities.add(attrs.identity);
      if (identities.size > 50) throw new Error("Finish with fewer than 50 unique images before importing another.");
      const image = v.state.schema.nodes.image.create({ src: attrs.src, alt: attrs.alt, title: attrs.title });
      const tr = closeHistory(v.state.tr.replaceWith(pending.from, pending.to, image).setMeta(key, { clear: true }));
      v.dispatch(tr);
      if (current()?.id === pending.id) { cancel(); return false; }
      // Explicit history boundary prevents following typing joining insertion.
      v.dispatch(closeHistory(v.state.tr));
      release(pending.id);
      return true;
    } catch (error) { cancel(); fail(error.message); return false; }
  }
  function admit(tr) {
    if (!current() || !tr.docChanged || tr.getMeta(key)?.clear) return true;
    const before = imageIdentities(view().state.doc), after = imageIdentities(tr.doc);
    if ([...after].some(identity => !before.has(identity))) {
      fail("Finish or cancel image import before adding another image reference."); return false;
    }
    return true;
  }
  return { plugin, start, preflight, complete, cancel, admit, pending: () => !!current(), id: () => current()?.id };
}
