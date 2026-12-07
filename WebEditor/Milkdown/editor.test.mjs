import test from "node:test";
import assert from "node:assert/strict";
import { mkdir, readFile, writeFile } from "node:fs/promises";
import { JSDOM } from "jsdom";
import { fixtures, observableBlocks, expectedEdit } from "./parity-fixtures.mjs";
import { encodeWhitespace } from "./markdown-whitespace.js";
await mkdir("../../build", { recursive: true });
const script = await readFile(
  "../../Sources/Scribbit/Resources/MilkdownEditor.js",
  "utf8",
);
const html = await readFile(
  "../../Sources/Scribbit/Resources/MilkdownIndex.html",
  "utf8",
);
async function setup(source = "Hello\n", options = {}) {
  const dom = new JSDOM(html.replace(/<script.*?<\/script>/s, ""), {
    url: "scribbit-milkdown://editor/MilkdownIndex.html?token=fixture-token&test=1",
    runScripts: "outside-only",
    pretendToBeVisual: true,
  });
  const win = dom.window,
    messages = [];
  win.TextEncoder = TextEncoder;
  win.TextDecoder = TextDecoder;
  win.ResizeObserver = class {
    observe() {}
    unobserve() {}
    disconnect() {}
  };
  win.imageObserverFixtures=[];
  win.IntersectionObserver = class {
    constructor(callback){this.callback=callback;win.imageObserverFixtures.push(this);}
    observe(target) {this.target=target;}
    unobserve() {}
    disconnect() {this.disconnected=true;}
  };
  win.matchMedia = () => ({
    matches: false,
    addEventListener() {},
    removeEventListener() {},
  });
  win.Range.prototype.getClientRects = () => [];
  win.Range.prototype.getBoundingClientRect = () => ({
    left: 0,
    right: 0,
    top: 0,
    bottom: 0,
    width: 0,
    height: 0,
  });
  win.HTMLElement.prototype.scrollIntoView = () => {};
  // JSDOM has no layout. Record each page scroll with how many bridge
  // messages preceded it, and reflect it in scrollY as a browser would.
  win.scrollPositions = [];
  win.scrollTo = (_x, y) => {
    win.scrollPositions.push({ y, messages: messages.length });
    Object.defineProperty(win, "scrollY", { value: y, configurable: true });
  };
  win.webkit = {
    messageHandlers: { richEditor: { postMessage: (v) => messages.push(v) } },
  };
  win.eval(script);
  for (let i = 0; i < 300 && !messages.some((m) => m.type === "ready"); i++)
    await new Promise((r) => setTimeout(r, 10));
  assert.ok(
    messages.some((m) => m.type === "ready"),
    JSON.stringify(messages),
  );
  win.scribbit.load({ generation: "generation-1", source, readOnly: false, ...options });
  const loaded = messages.findLast((m) => m.type === "loaded");
  return {
    dom,
    win,
    messages,
    loaded,
    get api() {
      return win.milkdownTest;
    },
    close: () => dom.window.close(),
  };
}
function flush(
  f,
  id = "request-1",
  inspection = false,
  committed = f.loaded.document,
) {
  f.win.scribbit.flush(id, inspection, {
    generation: "generation-1",
    document: committed,
  });
  return f.messages.findLast((m) =>
    ["snapshot", "flushError"].includes(m.type),
  );
}
function type(f, text) {
  const v = f.api.view();
  v.dispatch(
    v.state.tr.insertText(text, v.state.selection.from, v.state.selection.to),
  );
}
function enter(f) {
  return pressKey(f, "Enter");
}
function pressKey(f, key, modifiers = {}) {
  const v = f.api.view();
  let handled = false;
  v.someProp("handleKeyDown", (fn) => {
    if (
      fn(
        v,
        new f.win.KeyboardEvent("keydown", {
          key,
          keyCode: { Enter: 13, Tab: 9, Backspace: 8, Delete: 46 }[key],
          bubbles: true,
          ...modifiers,
        }),
      )
    ) {
      handled = true;
      return true;
    }
  });
  return handled;
}
function selectText(f, text, offset = 0) {
  const v = f.api.view();
  let position;
  v.state.doc.descendants((node, pos) => {
    if (node.isText && position === undefined && node.text.includes(text))
      position = pos + node.text.indexOf(text) + offset;
  });
  assert.notEqual(position, undefined, `Missing fixture text: ${text}`);
  v.dispatch(
    v.state.tr.setSelection(
      v.state.selection.constructor.near(v.state.doc.resolve(position)),
    ),
  );
}
test("serialization-only whitespace encoder cannot emit arbitrary markup", () => {
  assert.equal(encodeWhitespace({value: " \t\u00a0"}), "&#x20;&#x9;&#xa0;");
  for (const value of ["", "\n", "\r", "x", " <script>", "&#x20;", undefined])
    assert.throws(() => encodeWhitespace({value}), /Invalid whitespace/);
});
test("selection formatting toolbar is absent while formatting commands still work", async () => {
  const f = await setup("Format me\n");
  try {
    const v = f.api.view();
    v.focus();
    selectText(f, "Format");
    const from = v.state.selection.from;
    v.dispatch(v.state.tr.setSelection(v.state.selection.constructor.create(v.state.doc, from, from + 6)));
    for (const command of ["ToggleStrong", "ToggleEmphasis"]) {
      assert.equal(f.api.crepe.editor.action((ctx) => ctx.get("commands").call(command)), true, command);
    }
    assert.deepEqual(
      Array.from(v.state.doc.firstChild.firstChild.marks, (mark) => mark.type.name).sort(),
      ["emphasis", "strong"],
    );
    await new Promise((resolve) => setTimeout(resolve, 30));
    assert.equal(f.win.document.querySelector(".milkdown-toolbar"), null);
    const result = flush(f);
    assert.equal(result.type, "snapshot", JSON.stringify(result));
    assert.match(result.source, /Format/);
  } finally { f.close(); }
});
test("empty notes and empty paragraphs have no placeholder prompt", async () => {
  for (const source of ["", "An existing paragraph\n"]) {
    const f = await setup(source);
    try {
      assert.equal(f.loaded.accepted, true);
      if (source) {
        const v = f.api.view();
        v.dispatch(
          v.state.tr.setSelection(
            v.state.selection.constructor.near(
              v.state.doc.resolve(v.state.doc.content.size - 1),
            ),
          ),
        );
        enter(f);
      }
      assert.equal(
        f.api
          .view()
          .state.plugins.some((plugin) =>
            plugin.key.startsWith("CREPE_PLACEHOLDER"),
          ),
        false,
      );
      assert.equal(
        f.win.document.querySelector(".crepe-placeholder, [data-placeholder]"),
        null,
      );
      type(f, "A new thought");
      assert.ok(f.api.view().state.doc.textContent.includes("A new thought"));
    } finally {
      f.close();
    }
  }
});
test("native committed tree bypasses serializer for unchanged punctuation and Undo", async () => {
  const f = await setup("A * literal\n");
  try {
    assert.equal(f.loaded.accepted, true);
    let result = flush(f);
    assert.equal(result.type, "snapshot");
    assert.equal(Object.hasOwn(result, "source"), false);
    f.win.scribbit.unlock();
    type(f, "X");
    f.win.scribbit.undo();
    result = flush(f);
    assert.equal(Object.hasOwn(result, "source"), false);
    assert.equal(f.api.view().editable, false);
  } finally {
    f.close();
  }
});
test("schema uses the bundled Milkdown nodes and marks", async () => {
  const f = await setup();
  try {
    console.log(
      "MILKDOWN_SCHEMA",
      Object.keys(f.api.view().state.schema.nodes),
      Object.keys(f.api.view().state.schema.marks),
    );
    assert.ok(f.api.view().state.schema.nodes.bullet_list);
    assert.ok(f.api.view().state.schema.marks.strong);
  } finally {
    f.close();
  }
});
test("common Markdown corpus loads without broad escape/table/link rejection", async () => {
  const corpus = [
    "# Heading\n\n**bold** *emphasis*.\n",
    "- one\n- two\n",
    "- [ ] task\n- [x] done\n",
    "```python\ndef hi():\n    return True\n```\n",
    "A * literal\n",
    "\\#\n",
    "# Title \\#\\#\n",
    "[link](https://example.invalid)\n",
    "[link][id]\n\n[id]: https://example.invalid\n",
    "| A | B |\n| - | - |\n| a | b |\n",
    "Hello 👋 café é 漢字\n",
    "> a quote\n\n---\n",
    "- parent\n  - nested\n",
  ];
  const results = [];
  for (const source of corpus) {
    const f = await setup(source);
    try {
      results.push({
        source,
        accepted: f.loaded.accepted,
        reason: f.loaded.reason,
      });
      assert.equal(f.loaded.accepted, true, JSON.stringify(f.loaded));
      const s = flush(f);
      assert.equal(s.type, "snapshot");
      assert.equal(Object.hasOwn(s, "source"), false);
    } finally {
      f.close();
    }
  }
  await writeFile(
    "../../build/milkdown-corpus.json",
    JSON.stringify(results, null, 2) + "\n",
  );
});
test("actual keyboard input produces lists/code and snapshots are guarded", async () => {
  for (const [prefix, expected] of [
    ["-", "bullet_list"],
    ["```", "code_block"],
  ]) {
    const f = await setup("");
    try {
      type(f, prefix);
      const v = f.api.view(),
        { from, to } = v.state.selection;
      let handled = false;
      v.someProp("handleTextInput", (fn) => {
        if (fn(v, from, to, " ")) {
          handled = true;
          return true;
        }
      });
      assert.equal(handled, true, prefix);
      assert.equal(v.state.doc.firstChild.type.name, expected);
      const s = flush(f);
      console.log("INPUT_SNAPSHOT", prefix, s.type, s.message ?? s.source);
      assert.equal(s.type, "snapshot", JSON.stringify(s));
    } finally {
      f.close();
    }
  }
});
test("ordinary paragraph Enter and populated-list empty-next-item can save", async () => {
  for (const source of [
    "Paragraph\n",
    "- populated\n",
    "- [ ] populated\n",
    "1. populated\n",
    "```python\nprint(1)\n```\n",
  ]) {
    const f = await setup(source);
    try {
      const v = f.api.view();
      v.dispatch(
        v.state.tr.setSelection(
          v.state.selection.constructor.near(
            v.state.doc.resolve(v.state.doc.content.size - 1),
          ),
        ),
      );
      assert.equal(enter(f), true);
      const s = flush(f);
      console.log("ENTER_SNAPSHOT", source, s.type, s.message ?? s.source);
      assert.equal(s.type, "snapshot", JSON.stringify(s));
    } finally {
      f.close();
    }
  }
});
test("image/HTML sources fall back before becoming the editable rich document", async () => {
  for (const source of [
    "![alt](assets/x.png)\n",
    "<!-- comment -->\n\nText\n",
    "<script>bad()</script>\n",
  ]) {
    const f = await setup(source);
    try {
      assert.equal(f.loaded.accepted, false);
      assert.ok(f.loaded.reason);
    } finally {
      f.close();
    }
  }
});
test("inspection bypasses export and stale generation cannot authorize source-less save", async () => {
  const f = await setup();
  try {
    type(f, "more");
    const inspect = flush(f, "inspect", true);
    assert.equal(inspect.type, "snapshot");
    assert.equal(Object.hasOwn(inspect, "source"), false);
    f.win.scribbit.unlock();
    f.win.scribbit.flush("stale", false, {
      generation: "old",
      document: f.api.documentJSON(),
    });
    const s = f.messages.at(-1);
    assert.equal(s.type, "snapshot");
    assert.equal(typeof s.source, "string");
  } finally {
    f.close();
  }
});

test("characterize actual keyboard document versus serialized Markdown", async () => {
  const rows = [];
  for (const [source, action] of [
    ["Paragraph\n", "enter"],
    ["Paragraph\n", "two-enter"],
    ["- populated\n", "enter"],
    ["- [ ] populated\n", "enter"],
    ["1. populated\n", "enter"],
    ["```python\nprint(1)\n```\n", "enter"],
    ["", "bullet"],
    ["", "code"],
  ]) {
    const f = await setup(source);
    try {
      const v = f.api.view();
      if (action === "bullet" || action === "code") {
        const prefix = action === "bullet" ? "-" : "```";
        type(f, prefix);
        const { from, to } = v.state.selection;
        v.someProp("handleTextInput", (fn) => fn(v, from, to, " "));
      } else {
        v.dispatch(
          v.state.tr.setSelection(
            v.state.selection.constructor.near(
              v.state.doc.resolve(v.state.doc.content.size - 1),
            ),
          ),
        );
        enter(f);
        if (action === "two-enter") enter(f);
      }
      const serialized = f.api.crepe.getMarkdown();
      rows.push({
        source,
        action,
        document: v.state.doc.toJSON(),
        serialized,
        reparsed: f.api.parse(serialized).toJSON(),
      });
    } finally {
      f.close();
    }
  }
  await writeFile(
    "../../build/milkdown-keyboard-characterization.json",
    JSON.stringify(rows, null, 2) + "\n",
  );
});

test("one terminal caret and list spread are the ONLY export projections", async () => {
  const f = await setup();
  try {
    const p = (text) => ({
      type: "paragraph",
      ...(text ? { content: [{ type: "text", text }] } : {}),
    });
    const doc = (content) => ({ type: "doc", content });
    const equal = f.api.sameExportDocument;
    assert.equal(equal(doc([p("a"), p()]), doc([p("a")])), true);
    assert.equal(equal(doc([p("a"), p(), p()]), doc([p("a")])), false);
    assert.equal(
      equal(doc([p("a"), p(), p("b")]), doc([p("a"), p("b")])),
      false,
    );
    assert.equal(equal(doc([p("a"), p("b")]), doc([p("a")])), false);
    assert.equal(
      equal(
        doc([
          {
            type: "code_block",
            attrs: { language: "python" },
            content: [{ type: "text", text: "x\n" }],
          },
        ]),
        doc([
          {
            type: "code_block",
            attrs: { language: "python" },
            content: [{ type: "text", text: "x" }],
          },
        ]),
      ),
      false,
    );
    assert.equal(
      equal(
        doc([{ type: "unknown", attrs: { x: 1 } }]),
        doc([{ type: "unknown", attrs: { x: 2 } }]),
      ),
      false,
    );
    assert.equal(
      equal(
        doc([{ type: "ordered_list", attrs: { order: 1, spread: true } }]),
        doc([{ type: "ordered_list", attrs: { order: 1, spread: false } }]),
      ),
      true,
    );
    assert.equal(
      equal(
        doc([{ type: "ordered_list", attrs: { order: 1, spread: true } }]),
        doc([{ type: "ordered_list", attrs: { order: 2, spread: false } }]),
      ),
      false,
    );
  } finally {
    f.close();
  }
});
test("exact empty-line placeholders reopen and no-edit repeated cycles retain authority", async () => {
  for (const placeholder of ["<br>", "<br/>", "<br />"]) {
    const source = `Paragraph\n\n${placeholder}\n`;
    const f = await setup(source);
    try {
      assert.equal(f.loaded.accepted, true, JSON.stringify(f.loaded));
      let baseline = f.loaded.document;
      for (let i = 0; i < 5; i++) {
        const s = flush(f, `cycle-${i}`, false, baseline);
        assert.equal(s.type, "snapshot");
        assert.equal(Object.hasOwn(s, "source"), false);
        f.win.scribbit.unlock();
        f.win.scribbit.load({
          generation: "generation-1",
          source,
          readOnly: false,
        });
        baseline = f.messages.findLast((m) => m.type === "loaded").document;
      }
    } finally {
      f.close();
    }
  }
  for (const source of [
    '<br onclick="bad()">\n',
    "Text <br /> inline\n",
    '<br class="x"/>\n',
    "<div>text</div>\n",
  ]) {
    const f = await setup(source);
    try {
      assert.equal(f.loaded.accepted, false, source);
    } finally {
      f.close();
    }
  }
});
test("edited empty items/code whitespace are saved and can reopen; unrepresentable changes stay retained", async () => {
  for (const source of [
    "- populated\n",
    "- [ ] populated\n",
    "1. populated\n",
    "```python\nline\n\n```\n",
    "Paragraph\n",
  ]) {
    const f = await setup(source);
    try {
      const v = f.api.view();
      v.dispatch(
        v.state.tr.setSelection(
          v.state.selection.constructor.near(
            v.state.doc.resolve(v.state.doc.content.size - 1),
          ),
        ),
      );
      enter(f);
      if (source === "Paragraph\n") enter(f);
      const result = flush(f);
      assert.equal(result.type, "snapshot", JSON.stringify(result));
      f.win.scribbit.unlock();
      f.win.scribbit.load({
        generation: "generation-2",
        source: result.source,
        readOnly: false,
      });
      const loaded = f.messages.findLast((m) => m.type === "loaded");
      assert.equal(loaded.accepted, true, JSON.stringify(loaded));
    } finally {
      f.close();
    }
  }
});
test("read-only snapshots and save locks reject toolbar/transaction mutations", async () => {
  const f = await setup("Protected\n");
  try {
    const before = f.api.documentJSON();
    flush(f);
    type(f, "blocked");
    assert.deepEqual(f.api.documentJSON(), before);
    f.win.scribbit.unlock();
    f.win.scribbit.readOnly(true);
    type(f, "blocked");
    assert.deepEqual(f.api.documentJSON(), before);
  } finally {
    f.close();
  }
});

test("code language, literal escapes and table edits preserve actual semantic state", async () => {
  for (const source of [
    "A * literal\n",
    "\\#\n",
    "# Title \\#\\#\n",
    "[link][id]\n\n[id]: https://example.invalid\n",
    "| A | B |\n| - | - |\n| a | b |\n",
    '```python\nvalue = "👋"\n\n```\n',
  ]) {
    const f = await setup(source);
    try {
      assert.equal(f.loaded.accepted, true, JSON.stringify(f.loaded));
      const v = f.api.view();
      const at = source.startsWith("|") ? 4 : source.startsWith("```") ? 1 : 1;
      v.dispatch(v.state.tr.insertText("X", at));
      const s = flush(f);
      assert.equal(
        s.type,
        "snapshot",
        JSON.stringify({
          input: source,
          ...s,
          document: v.state.doc.toJSON(),
          serialized: f.api.crepe.getMarkdown(),
          reparsed: f.api.parse(f.api.crepe.getMarkdown()).toJSON(),
        }),
      );
      assert.ok(s.source.includes("X"));
      const before = v.state.doc.toJSON(),
        reparsed = f.api.parse(s.source).toJSON();
      assert.equal(f.api.sameExportDocument(before, reparsed), true);
    } finally {
      f.close();
    }
  }
});
test("pending composition, image paste, and stale clears do not authorize data loss", async () => {
  const f = await setup("Retain\n");
  try {
    const before = f.api.documentJSON();
    const paste = new f.win.Event("paste", { bubbles: true, cancelable: true });
    Object.defineProperty(paste, "clipboardData", {
      value: { files: [{ type: "image/png" }], getData: () => "" },
    });
    f.api.view().dom.dispatchEvent(paste);
    assert.deepEqual(f.api.documentJSON(), before);
    assert.match(f.messages.at(-1).message, /Image paste is not supported/);
    f.win.scribbit.clear("old-generation");
    assert.deepEqual(f.api.documentJSON(), before);
    f.win.scribbit.load({
      generation: "generation-2",
      source: "New document\n",
      readOnly: false,
    });
    f.win.scribbit.clear("generation-1");
    assert.equal(f.api.view().state.doc.textContent, "New document");
    f.win.scribbit.clear("generation-2");
    assert.equal(f.api.view().state.doc.textContent, "");
    assert.equal(f.api.view().editable, false);
  } finally {
    f.close();
  }
});
test("normal rich history and read-only restore do not overwrite latest content", async () => {
  const f = await setup("Original\n");
  try {
    type(f, "A");
    const edited = f.api.documentJSON();
    f.win.scribbit.undo();
    assert.deepEqual(f.api.documentJSON(), f.loaded.document);
    f.win.scribbit.redo();
    assert.deepEqual(f.api.documentJSON(), edited);
    const checkpoint = f.api.documentJSON();
    f.win.scribbit.restore({
      generation: "recovered",
      revision: 7,
      document: checkpoint,
    });
    assert.deepEqual(f.api.documentJSON(), checkpoint);
    assert.equal(f.messages.at(-1).type, "restored");
    f.win.scribbit.clear("generation-1");
    assert.deepEqual(f.api.documentJSON(), checkpoint);
  } finally {
    f.close();
  }
});

test("composition settlement waits for real ProseMirror DOM composition events", async () => {
  const f = await setup("Committed\n");
  try {
    const v = f.api.view();
    v.dom.dispatchEvent(
      new f.win.CompositionEvent("compositionstart", {
        bubbles: true,
        data: "",
      }),
    );
    assert.equal(v.composing, true);
    f.win.scribbit.flush("composing", false, {
      generation: "generation-1",
      document: f.loaded.document,
    });
    assert.equal(
      f.messages.some((m) => m.id === "composing"),
      false,
    );
    v.dom.dispatchEvent(
      new f.win.CompositionEvent("compositionend", { bubbles: true, data: "" }),
    );
    await new Promise((r) => setTimeout(r, 80));
    const result = f.messages.find((m) => m.id === "composing");
    assert.equal(result?.type, "snapshot");
    assert.equal(Object.hasOwn(result, "source"), false);
  } finally {
    f.close();
  }
});

test("unused and duplicate reference definitions fall back instead of disappearing", async () => {
  for (const source of [
    "Text\n\n[future]: https://example.invalid\n",
    "[use][id]\n\n[id]: https://first.invalid\n[id]: https://second.invalid\n",
    "[use][id]\n\n[id]: https://example.invalid\n[orphan]: https://keep.invalid\n",
  ]) {
    const f = await setup(source);
    try {
      assert.equal(f.loaded.accepted, false, source);
      assert.ok(f.loaded.reason);
    } finally {
      f.close();
    }
  }
  const f = await setup('[use][id]\n\n[id]: https://example.invalid "title"\n');
  try {
    assert.equal(f.loaded.accepted, true);
    type(f, "X");
    const s = flush(f);
    assert.equal(s.type, "snapshot");
    assert.ok(s.source.includes("https://example.invalid"));
    assert.ok(s.source.includes("title"));
  } finally {
    f.close();
  }
});
test("multiline clipboard text and code whitespace use actual upstream-compatible slices", async () => {
  for (const source of ["Start\n", "```python\npass\n```\n"]) {
    const f = await setup(source);
    try {
      const v = f.api.view();
      const paste = new f.win.Event("paste", {
        bubbles: true,
        cancelable: true,
      });
      Object.defineProperty(paste, "clipboardData", {
        value: {
          files: [],
          getData: (kind) =>
            kind === "text/plain" ? "one\r\n  two\r\nthree" : "",
        },
      });
      v.dom.dispatchEvent(paste);
      const s = flush(f);
      assert.equal(s.type, "snapshot", JSON.stringify(s));
      assert.ok(s.source.includes("one"));
      assert.ok(s.source.includes("three"));
      if (source.startsWith("```"))
        assert.ok(s.source.includes("one\n  two\nthree"));
    } finally {
      f.close();
    }
  }
});

function pasteFormats(f, formats) {
  const event = new f.win.Event("paste", { bubbles: true, cancelable: true });
  Object.defineProperty(event, "clipboardData", {
    value: { files: [], getData: (kind) => formats[kind] ?? "" },
  });
  f.api.view().dom.dispatchEvent(event);
}
test("rich clipboard copies HTML plus readable text and preserves formatted lists on paste", async () => {
  const f = await setup("- **one**\n- two\n");
  try {
    const v = f.api.view(), textRanges = [];
    v.state.doc.descendants((node, pos) => {
      if (node.isText) textRanges.push([pos, pos + node.nodeSize]);
    });
    v.dispatch(v.state.tr.setSelection(v.state.selection.constructor.create(
      v.state.doc, textRanges[0][0], textRanges.at(-1)[1],
    )));
    const formats = {};
    const copy = new f.win.Event("copy", { bubbles: true, cancelable: true });
    Object.defineProperty(copy, "clipboardData", {
      value: { clearData() {}, setData: (kind, value) => { formats[kind] = value; } },
    });
    v.dom.dispatchEvent(copy);
    assert.match(formats["text/html"], /<ul/);
    assert.match(formats["text/html"], /<strong>one<\/strong>/);
    assert.equal(formats["text/plain"], "one\ntwo");
    pasteFormats(f, formats);
    assert.equal(v.state.doc.firstChild.type.name, "bullet_list");
    assert.equal(v.state.doc.firstChild.childCount, 2);
    assert.equal(v.state.doc.textContent, "onetwo");
    assert.equal(v.state.doc.firstChild.firstChild.firstChild.firstChild.marks[0].type.name, "strong");
    const result = flush(f);
    assert.equal(result.type, "snapshot", JSON.stringify(result));
  } finally { f.close(); }
});
test("external HTML paste keeps supported structure while code paste stays literal", async () => {
  for (const code of [false, true]) {
    const f = await setup(code ? "```text\nstart\n```\n" : "\n");
    try {
      if (code) selectText(f, "start", 5);
      pasteFormats(f, {
        "text/html": "<ol start='3'><li><p><em>alpha</em></p></li><li><p>beta</p></li></ol>",
        "text/plain": "alpha\nbeta",
      });
      const doc = f.api.view().state.doc;
      if (code) {
        assert.equal(doc.firstChild.type.name, "code_block");
        assert.equal(doc.firstChild.textContent, "startalpha\nbeta");
      } else {
        assert.equal(doc.firstChild.type.name, "ordered_list");
        assert.equal(doc.firstChild.attrs.order, 3);
        assert.equal(doc.firstChild.firstChild.firstChild.firstChild.marks[0].type.name, "emphasis");
      }
      const result = flush(f);
      assert.equal(result.type, "snapshot", JSON.stringify(result));
    } finally { f.close(); }
  }
});
test("rich HTML paste cannot bypass unsupported-node, read-only or quota guards", async () => {
  const f = await setup("Retain me\n");
  try {
    const v = f.api.view(), before = v.state.doc;
    pasteFormats(f, { "text/html": '<p>text<img src="https://example.invalid/image.png"></p>', "text/plain": "text" });
    assert.ok(v.state.doc.eq(before));
    assert.match(f.messages.findLast((m) => m.type === "error").message, /not supported/);
    f.win.scribbit.readOnly(true);
    pasteFormats(f, { "text/html": "<p><strong>blocked</strong></p>", "text/plain": "blocked" });
    assert.ok(v.state.doc.eq(before));
    f.win.scribbit.readOnly(false);
    pasteFormats(f, { "text/html": "<p>" + "x".repeat(2 * 1024 * 1024) + "</p>", "text/plain": "x" });
    assert.ok(v.state.doc.eq(before));
  } finally { f.close(); }
});

test("empty table cells and task toggles survive edited Markdown and reopen", async () => {
  for (const source of [
    "| A | B |\n| - | - |\n|  | value |\n",
    "|  | B |\n| - | - |\n| a |  |\n",
    "- [ ] task\n",
  ]) {
    const f = await setup(source);
    try {
      assert.equal(f.loaded.accepted, true, JSON.stringify(f.loaded));
      const v = f.api.view();
      if (source.startsWith("-")) {
        let item;
        v.state.doc.descendants((node, pos) => {
          if (node.type.name === "list_item" && item === undefined)
            item = { node, pos };
        });
        v.dispatch(
          v.state.tr.setNodeMarkup(item.pos, undefined, {
            ...item.node.attrs,
            checked: true,
          }),
        );
      } else {
        v.dispatch(v.state.tr.insertText("X", 4));
      }
      const s = flush(f);
      assert.equal(s.type, "snapshot", JSON.stringify(s));
      if (source.startsWith("-")) assert.ok(s.source.includes("[x]"));
      f.win.scribbit.unlock();
      f.win.scribbit.load({
        generation: "generation-2",
        source: s.source,
        readOnly: false,
      });
      assert.equal(
        f.messages.findLast((m) => m.type === "loaded").accepted,
        true,
      );
    } finally {
      f.close();
    }
  }
});

test("loaded native baseline includes upstream caret settlement; focus does not create dirty intent or undo", async () => {
  for (const source of [
    "Paragraph\n",
    "- item\n",
    "```python\nx\n```\n",
    "| A |\n| - |\n| value |\n",
  ]) {
    const f = await setup(source);
    try {
      const loaded = f.messages.findLastIndex((m) => m.type === "loaded"),
        v = f.api.view();
      v.focus();
      v.dispatch(v.state.tr.setSelection(v.state.selection));
      await new Promise((r) => setTimeout(r, 20));
      assert.equal(
        f.messages.slice(loaded + 1).some((m) => m.type === "changed"),
        false,
        source,
      );
      assert.deepEqual(f.api.documentJSON(), f.loaded.document);
      const snapshot = flush(f);
      assert.equal(snapshot.type, "snapshot");
      assert.equal(Object.hasOwn(snapshot, "source"), false, source);
      f.win.scribbit.unlock();
      const before = f.api.documentJSON();
      f.win.scribbit.undo();
      assert.deepEqual(f.api.documentJSON(), before);
      f.win.scribbit.load({
        generation: "generation-new",
        source: "Next note\n",
        readOnly: false,
      });
      const newBaseline = f.api.documentJSON();
      f.win.scribbit.clear("generation-1");
      await new Promise((r) => setTimeout(r, 100));
      assert.deepEqual(f.api.documentJSON(), newBaseline);
    } finally {
      f.close();
    }
  }
});

test("actual Tab and Shift-Tab indent/outdent a list without losing content", async () => {
  const f = await setup("- parent\n- child\n");
  try {
    const v = f.api.view();
    let childPosition;
    v.state.doc.descendants((node, pos) => {
      if (node.isText && node.text === "child") childPosition = pos;
    });
    v.dispatch(
      v.state.tr.setSelection(
        v.state.selection.constructor.near(
          v.state.doc.resolve(childPosition + 2),
        ),
      ),
    );
    const press = (shift) => {
      let handled = false;
      v.someProp("handleKeyDown", (fn) => {
        if (
          fn(
            v,
            new f.win.KeyboardEvent("keydown", {
              key: "Tab",
              keyCode: 9,
              shiftKey: shift,
              bubbles: true,
            }),
          )
        ) {
          handled = true;
          return true;
        }
      });
      return handled;
    };
    assert.equal(press(false), true);
    let s = flush(f);
    assert.equal(s.type, "snapshot", JSON.stringify(s));
    assert.ok(s.source.includes("child"));
    f.win.scribbit.unlock();
    assert.equal(press(true), true);
    s = flush(f, "outdent");
    assert.equal(s.type, "snapshot", JSON.stringify(s));
    assert.equal(v.state.doc.textContent, "parentchild");
  } finally {
    f.close();
  }
});

test("upstream anchor sanitizer neutralizes unsafe schemes without mutating stored destinations", async () => {
  const f = await setup("A link\n");
  try {
    const v = f.api.view();
    for (const href of [
      "javascript:alert(1)",
      "JaVaScRiPt:alert(1)",
      "vbscript:msgbox(1)",
      "data:text/html,test",
      "file:///tmp/note",
      "java\tscript:alert(1)",
      "java\nscript:alert(1)",
      "java\u0000script:alert(1)",
      "java\u200bscript:alert(1)",
      "\ufeffjavascript:alert(1)",
    ]) {
      const mark = v.state.schema.marks.link.create({
        href,
        title: "Retained title",
      });
      v.dispatch(v.state.tr.removeMark(1, 7).addMark(1, 7, mark));
      const anchor = v.dom.querySelector("a");
      assert.ok(anchor, href);
      assert.equal(anchor.getAttribute("href"), "", href);
      let stored;
      v.state.doc.descendants((node) => {
        if (node.isText)
          stored =
            node.marks.find((m) => m.type.name === "link")?.attrs.href ??
            stored;
      });
      assert.equal(stored, href);
    }
    for (const href of [
      "https://example.invalid/x",
      "http://example.invalid",
      "mailto:test@example.invalid",
      "../assets/note.md",
      "#heading",
      "?query=value",
      "javascript%3Aalert(1)",
      "%6aavascript:alert(1)",
    ]) {
      v.dispatch(
        v.state.tr
          .removeMark(1, 7)
          .addMark(1, 7, v.state.schema.marks.link.create({ href })),
      );
      const anchor = v.dom.querySelector("a");
      assert.equal(anchor.getAttribute("href"), href);
      // Encoded protocol punctuation/letters are relative URL text, not schemes.
      assert.ok(
        !["javascript:", "data:", "vbscript:", "file:"].includes(
          anchor.protocol,
        ),
        href,
      );
    }
  } finally {
    f.close();
  }
});

test("unsafe source links retain destinations and literal code URLs stay code", async () => {
  for (const source of [
    "[link](javascript:alert)\n",
    "[link](java&#x73;cript:alert)\n",
    "[link](data:text/html,test)\n",
    "[link](file:///tmp/note)\n",
    "[link][id]\n\n[id]: vbscript:alert\n",
    "`javascript:alert(1)`\n\n```text\ndata:text/html,test\n```\n",
  ]) {
    const f = await setup(source);
    try {
      assert.equal(f.loaded.accepted, true, JSON.stringify(f.loaded));
      for (const anchor of f.api.view().dom.querySelectorAll("a"))
        assert.equal(anchor.getAttribute("href"), "", source);
      assert.equal(Object.hasOwn(flush(f), "source"), false, source);
      f.win.scribbit.unlock();
      type(f, "X");
      const result = flush(f, "edited");
      assert.equal(result.type, "snapshot", JSON.stringify(result));
      if (source.startsWith("`"))
        assert.ok(result.source.includes("javascript:alert(1)"));
      else assert.match(result.source, /(?:javascript|data|file|vbscript):/);
    } finally {
      f.close();
    }
  }
});

test("mode replacement imports latest unsaved source and rejects a departed generation", async () => {
  const f = await setup("Original note\n");
  try {
    type(f, "Rich ");
    const exported = flush(f, "to-source");
    assert.equal(exported.type, "snapshot");
    assert.ok(exported.source.includes("Rich Original note"));
    f.win.scribbit.clear("generation-1");
    const nativeDraft = exported.source + "\nNewest native edit\n";
    f.win.scribbit.load({
      generation: "generation-2",
      source: nativeDraft,
      readOnly: false,
    });
    const loaded = f.messages.findLast((m) => m.type === "loaded");
    assert.equal(loaded.accepted, true);
    assert.equal(f.api.view().editable, true);
    assert.ok(
      f.api.view().state.doc.textContent.includes("Newest native edit"),
    );
    const newestTree = f.api.documentJSON();
    f.win.scribbit.clear("generation-1");
    assert.deepEqual(f.api.documentJSON(), newestTree);
    f.win.scribbit.flush("no-edit-after-mode", false, {
      generation: "generation-2",
      document: loaded.document,
    });
    const snapshot = f.messages.findLast((m) => m.type === "snapshot");
    assert.equal(Object.hasOwn(snapshot, "source"), false);
    f.win.scribbit.unlock();
    f.win.scribbit.undo();
    assert.deepEqual(f.api.documentJSON(), newestTree);
  } finally {
    f.close();
  }
});

test("nesting boundary rejects deep edits before mutation and preserves a saveable draft", async () => {
  const f = await setup("original\n");
  try {
    const v = f.api.view(), schema = v.state.schema;
    function nested(wrappers) {
      let node = schema.nodes.paragraph.create(null, schema.text("deep"));
      for (let i = 0; i < wrappers; i++)
        node = schema.nodes.blockquote.create(null, node);
      return schema.topNodeType.create(null, node);
    }
    assert.doesNotThrow(() => f.api.boundedDocumentJSON(nested(97)));
    assert.throws(() => f.api.boundedDocumentJSON(nested(98)), /nesting limit/);
    const before = v.state.doc;
    v.dispatch(v.state.tr.replaceWith(0, before.content.size, nested(98).content));
    assert.ok(v.state.doc.eq(before));
    assert.match(f.messages.findLast((m) => m.type === "error").message, /nesting limit/);
    assert.equal(flush(f).type, "snapshot");
  } finally {
    f.close();
  }
});

test("oversized rich paste is rejected before mutation and the existing draft stays saveable", async () => {
  const f = await setup("Original\n");
  try {
    const v = f.api.view();
    const original = f.api.documentJSON();
    const paste = new f.win.Event("paste", { bubbles: true, cancelable: true });
    Object.defineProperty(paste, "clipboardData", {
      value: {
        files: [],
        getData: (kind) =>
          kind === "text/plain" ? "x".repeat(2 * 1024 * 1024) : "",
      },
    });
    v.dom.dispatchEvent(paste);
    assert.deepEqual(f.api.documentJSON(), original);
    assert.equal(v.editable, true);
    assert.ok(
      f.messages.some(
        (m) => m.type === "error" && m.message.includes("Switch to Source"),
      ),
    );
    const result = flush(f, "after-rejected-paste");
    assert.equal(result.type, "snapshot");
    assert.equal(Object.hasOwn(result, "source"), false);
  } finally {
    f.close();
  }
});

test("a loaded rich draft can grow past import threshold and export completely", async () => {
  for (const character of ["x", "/"]) {
    const f = await setup("Original\n");
    try {
      const addition = character.repeat(1024 * 1024 + 32);
      type(f, addition);
      const result = flush(f, "grown-rich-draft");
      assert.equal(result.type, "snapshot");
      assert.ok(result.source.startsWith(addition + "Original"));
      assert.ok(Buffer.byteLength(result.source) > 1024 * 1024);
      assert.equal(
        result.document.content[0].content[0].text.length,
        addition.length + 8,
      );
      f.win.scribbit.unlock();
      f.win.scribbit.load({
        generation: "next-open",
        source: result.source,
        readOnly: false,
      });
      const rejected = f.messages.findLast((m) => m.type === "loaded");
      assert.equal(rejected.accepted, false); // On next open native Source owns larger files.
      assert.match(rejected.reason, /1 MiB/);
    } finally {
      f.close();
    }
  }
});

test("canonical JSON quota counts exact UTF-8 bytes and many-node overhead", async () => {
  const f = await setup();
  try {
    const schema = f.api.view().state.schema;
    const doc = (text) =>
      schema.nodes.doc.create(null, [
        schema.nodes.paragraph.create(null, schema.text(text)),
      ]);
    const overhead = Buffer.byteLength(JSON.stringify(doc("x").toJSON())) - 1;
    const quota = 2 * 1024 * 1024;
    for (const unit of ["🐸", '/🐸\u2028\u2029\b\f\n\r\t"\\']) {
      const unitBytes = Buffer.byteLength(JSON.stringify(unit)) - 2;
      const repeats = Math.floor((quota - overhead) / unitBytes);
      const exact =
        unit.repeat(repeats) +
        "x".repeat(quota - overhead - repeats * unitBytes);
      assert.equal(
        Buffer.byteLength(
          JSON.stringify(f.api.boundedDocumentJSON(doc(exact))),
        ),
        quota,
      );
      assert.throws(() => f.api.boundedDocumentJSON(doc(exact + "x")), /2 MiB/);
    }
    const paragraph = schema.nodes.paragraph.create(null, schema.text("x"));
    const many = schema.nodes.doc.create(null, Array(40000).fill(paragraph));
    assert.throws(() => f.api.boundedDocumentJSON(many), /2 MiB/);
    const before = f.api.documentJSON();
    const v = f.api.view();
    v.dispatch(
      v.state.tr.replaceWith(0, v.state.doc.content.size, many.content),
    );
    assert.deepEqual(f.api.documentJSON(), before);
    f.win.scribbit.load({
      generation: "node-heavy-import",
      source: "x\n\n".repeat(40000),
      readOnly: false,
    });
    const rejected = f.messages.findLast((m) => m.type === "loaded");
    assert.equal(rejected.accepted, false);
    assert.match(rejected.reason, /2 MiB/);
    assert.deepEqual(f.api.documentJSON(), before); // Rejected before DOM replacement.
  } finally {
    f.close();
  }
});

test("transaction JSON admission component timings exclude DOM and whole-app claims", async () => {
  const cells = [];
  for (const size of [4096, 65536, 1048576]) {
    const f = await setup("x".repeat(size));
    try {
      const v = f.api.view();
      const tr = v.state.tr.insertText("x", 1);
      for (let i = 0; i < 5; i++)
        assert.equal(f.api.admitTransaction(tr), true);
      const samples = [];
      for (let i = 0; i < 30; i++) {
        const start = performance.now();
        assert.equal(f.api.admitTransaction(tr), true);
        samples.push(performance.now() - start);
      }
      samples.sort((a, b) => a - b);
      cells.push({
        sourceBytes: size,
        samples: samples.length,
        medianMilliseconds: samples[15],
        p95Milliseconds: samples[28],
      });
    } finally {
      f.close();
    }
  }
  await writeFile(
    "../../build/milkdown-admission-benchmark.json",
    JSON.stringify(
      {
        node: process.version,
        platform: process.platform,
        architecture: process.arch,
        scope:
          "Actual bundled transaction gate only. No DOM/layout/WebKit/whole-app claim.",
        cells,
      },
      null,
      2,
    ) + "\n",
  );
});

test("lifting an ordered child into a bullet sibling saves despite stale visual marker metadata", async () => {
  for (const source of [
    "- one\n  1. two\n",
    "- one\n\n  3. two\n",
    "- [ ] one\n  1. [x] two\n",
    "- [x] one\n  1. [ ] two\n",
  ]) {
    const f = await setup(source);
    try {
      assert.equal(f.loaded.accepted, true, JSON.stringify(f.loaded));
      selectText(f, "two");
      assert.equal(pressKey(f, "Tab", { shiftKey: true }), true);
      const actual = f.api.documentJSON();
      assert.equal(actual.content[0].type, "bullet_list");
      assert.equal(actual.content[0].content[1].attrs.listType, "ordered");
      const result = flush(f, "lift-into-bullet");
      assert.equal(result.type, "snapshot", JSON.stringify(result));
      const reopened = await setup(result.source);
      try {
        assert.equal(reopened.loaded.accepted, true);
        const list = reopened.api.view().state.doc.firstChild;
        assert.equal(list.type.name, "bullet_list");
        assert.equal(list.childCount, 2);
        assert.equal(list.child(0).textContent, "one");
        assert.equal(list.child(1).textContent, "two");
        const checks = [];
        list.forEach((item) => checks.push(item.attrs.checked));
        assert.deepEqual(
          checks,
          source.startsWith("- [ ]")
            ? [false, true]
            : source.startsWith("- [x]")
              ? [true, false]
              : [null, null],
        );
        assert.equal(Object.hasOwn(flush(reopened), "source"), false);
        f.win.scribbit.unlock();
        f.win.scribbit.undo();
        const undone = flush(f, "undo-mixed-lift");
        assert.equal(undone.type, "snapshot");
        assert.equal(Object.hasOwn(undone, "source"), false); // Exact native baseline, no edited serialization.
      } finally {
        reopened.close();
      }
    } finally {
      f.close();
    }
  }
});

test("marker normalization never hides order, checkbox, text, nesting, paragraph or custom-attribute loss", async () => {
  const f = await setup("3. one\n4. two\n");
  try {
    const original = f.api.documentJSON();
    const check = (mutate) => {
      const changed = structuredClone(original);
      mutate(changed);
      assert.equal(f.api.sameExportDocument(changed, original), false);
      assert.ok(f.api.exportDifference(changed, original));
    };
    check((doc) => {
      doc.content[0].attrs.order = 7;
    });
    check((doc) => {
      doc.content[0].content[1].attrs.checked = false;
    });
    check((doc) => {
      doc.content[0].content[1].attrs.label = "custom-marker";
    });
    check((doc) => {
      doc.content[0].content[1].attrs.listType = "custom-list";
    });
    check((doc) => {
      doc.content[0].content[1].attrs.unrecognized = "keep";
    });
    check((doc) => {
      doc.content[0].content[1].content[0].content[0].text = "changed";
    });
    check((doc) => {
      doc.content[0].content[1].content.push({ type: "paragraph" });
    });
    check((doc) => {
      doc.content[0].content.push({
        type: "list_item",
        attrs: {
          label: "5.",
          listType: "ordered",
          checked: null,
          spread: false,
        },
        content: [{ type: "paragraph" }],
      });
    });
    check((doc) => {
      doc.content[0].content[0].content.push({
        type: "bullet_list",
        attrs: { spread: false },
        content: [doc.content[0].content.pop()],
      });
    });
  } finally {
    f.close();
  }
});

test("actual public list commands, split/merge, indent/lift and checkbox UI remain saveable", async () => {
  for (const source of [
    "- one\n- two\n",
    "* one\n* two\n",
    "+ one\n+ two\n",
    "3. one\n4. two\n",
    "- [ ] one\n- [x] two\n",
    "- **one** and `code`\n- [two](https://example.invalid)\n",
  ])
    for (const operation of [
      "split",
      "indent-lift",
      "merge",
      "empty-exit",
      "checkbox",
    ]) {
      const f = await setup(source);
      try {
        assert.equal(f.loaded.accepted, true);
        selectText(
          f,
          "two",
          operation === "split" ? 1 : operation === "empty-exit" ? 3 : 0,
        );
        if (operation === "split") assert.equal(enter(f), true);
        if (operation === "indent-lift") {
          assert.equal(pressKey(f, "Tab"), true);
          assert.equal(pressKey(f, "Tab", { shiftKey: true }), true);
        }
        if (operation === "merge") assert.equal(pressKey(f, "Backspace"), true);
        if (operation === "empty-exit") {
          assert.equal(enter(f), true);
          assert.equal(enter(f), true);
        }
        if (operation === "checkbox" && source.startsWith("- [")) {
          const target = f.api.view().dom.querySelectorAll(".label-wrapper")[1];
          assert.ok(target);
          target.dispatchEvent(
            new f.win.MouseEvent("pointerdown", {
              bubbles: true,
              cancelable: true,
            }),
          );
          assert.equal(
            f.api.view().state.doc.firstChild.child(1).attrs.checked,
            false,
          );
        }
        const result = flush(f, operation);
        assert.equal(
          result.type,
          "snapshot",
          `${source} ${operation}: ${JSON.stringify(result)}`,
        );
      } finally {
        f.close();
      }
    }
  for (const [command, nodeName] of [
    ["WrapInBulletList", "bullet_list"],
    ["WrapInOrderedList", "ordered_list"],
  ]) {
    const f = await setup("one\n\ntwo\n");
    try {
      selectText(f, "two");
      assert.equal(
        f.api.crepe.editor.action((ctx) => ctx.get("commands").call(command)),
        true,
      );
      assert.equal(f.api.view().state.doc.child(1).type.name, nodeName);
      assert.equal(flush(f).type, "snapshot");
    } finally {
      f.close();
    }
  }
});

test("list boundary spaces save and reopen exactly instead of being trimmed", async () => {
  for (const source of [
    "- first\n- second\n",
    "3. first\n4. second\n",
    "- [ ] first\n- [x] second\n",
    "- outer\n  - first\n  - second\n",
  ]) {
    for (const count of [1, 2, 4]) {
      for (const position of ["leading", "trailing", "empty-item"]) {
        const f = await setup(source);
        try {
          assert.equal(f.loaded.accepted, true);
          selectText(f, "first", position === "leading" ? 0 : 5);
          if (position === "empty-item") assert.equal(enter(f), true);
          type(f, " ".repeat(count));
          const before = f.api.documentJSON();
          const result = flush(f);
          assert.equal(result.type, "snapshot", `${position} ${count}: ${JSON.stringify(result)}`);
          assert.ok(result.source.includes("&#x20;"));
          assert.equal(f.api.sameExportDocument(before, f.api.parse(result.source).toJSON()), true);
          f.win.scribbit.unlock();
          f.win.scribbit.load({ generation: "reopened", source: result.source, readOnly: false });
          assert.equal(f.messages.findLast((m) => m.type === "loaded").accepted, true);
          assert.equal(f.api.sameExportDocument(before, f.api.documentJSON()), true);
        } finally { f.close(); }
      }
    }
  }
});

test("safe text encoding leaves code handlers, internal spaces and Undo authority intact", async () => {
  for (const source of ["- first\n", "- `first `\n", "```text\nfirst \n```\n", "first\n"]) {
    const f = await setup(source);
    try {
      selectText(f, "first", 2);
      type(f, " ");
      const before = f.api.documentJSON();
      const result = flush(f);
      assert.equal(result.type, "snapshot", JSON.stringify(result));
      assert.equal(f.api.sameExportDocument(before, f.api.parse(result.source).toJSON()), true);
      f.win.scribbit.unlock();
      f.win.scribbit.undo();
      assert.equal(flush(f, "undo-boundary-space").source, undefined);
    } finally { f.close(); }
  }
});

test("supported editing must export and reopen with independent observable expectations", async () => {
  let completed = 0;
  for (const fixture of fixtures.contexts)
    for (const offset of fixtures.offsets)
      for (const insertion of fixtures.insertions) {
        const f = await setup(fixture.source);
        const label = `${fixture.id} offset=${offset} insertion=${JSON.stringify(insertion)}`;
        try {
          assert.equal(f.loaded.accepted, true, label);
          const expected = expectedEdit(f.api.view().state.doc, fixture, offset, insertion);
          selectText(f, "first", offset);
          type(f, insertion);
          assert.deepEqual(observableBlocks(f.api.view().state.doc), expected, `edit: ${label}`);
          const result = flush(f);
          assert.equal(result.type, "snapshot", `${label}: ${JSON.stringify(result)}`);
          f.win.scribbit.unlock();
          f.win.scribbit.load({generation: "parity-reopen", source: result.source, readOnly: false});
          assert.equal(f.messages.findLast((m) => m.type === "loaded").accepted, true, label);
          assert.deepEqual(observableBlocks(f.api.view().state.doc), expected, `reopen: ${label}`);
          completed++;
        } finally { f.close(); }
      }
  assert.equal(completed, fixtures.contexts.length * fixtures.offsets.length * fixtures.insertions.length);
  await writeFile("../../build/milkdown-supported-parity.json",
    JSON.stringify({ contexts: fixtures.contexts.length, edits: completed, refused: 0 }, null, 2) + "\n");
});

test("whitespace-only formatting and literal entity-like text remain exact", async () => {
  for (const id of ["strong", "emphasis", "strike", "link", "nested-marks", "marked-table"]) {
    const fixture = fixtures.contexts.find((entry) => entry.id === id);
    const f = await setup(fixture.source);
    try {
      const v = f.api.view();
      const expected = observableBlocks(v.state.doc);
      const index = expected.findIndex((block) => block.runs[0]?.text === "first");
      expected[index].runs = [{ text: " ", marks: structuredClone(fixture.runs[0].marks) }];
      selectText(f, "first");
      const from = v.state.selection.from;
      v.dispatch(v.state.tr.setSelection(v.state.selection.constructor.create(v.state.doc, from, from + 5)));
      type(f, " ");
      assert.deepEqual(observableBlocks(v.state.doc), expected, id);
      const result = flush(f);
      assert.equal(result.type, "snapshot", `${id}: ${JSON.stringify(result)}`);
      f.win.scribbit.load({generation: "only-space", source: result.source, readOnly: false});
      assert.equal(f.messages.findLast((m) => m.type === "loaded").accepted, true, id);
      assert.deepEqual(observableBlocks(f.api.view().state.doc), expected, id);
    } finally { f.close(); }
  }
  const f = await setup("first\n");
  try {
    const fixture = fixtures.contexts.find((entry) => entry.id === "paragraph");
    const literal = " &#x20; <script> \u00a0 ";
    const expected = expectedEdit(f.api.view().state.doc, fixture, 2, literal);
    selectText(f, "first", 2);
    type(f, literal);
    const result = flush(f);
    assert.equal(result.type, "snapshot", JSON.stringify(result));
    f.win.scribbit.load({generation: "literal-text", source: result.source, readOnly: false});
    assert.equal(f.messages.findLast((m) => m.type === "loaded").accepted, true);
    assert.deepEqual(observableBlocks(f.api.view().state.doc), expected);
    assert.equal(f.api.view().dom.querySelector("script"), null);
  } finally { f.close(); }
});

test("list indentation before a soft break preserves exact whitespace and break kind", async () => {
  const fixture = "PRIVATE_TEST_FIXTURE";
  const ordinary = await setup(`- ${fixture}\n- next\n`);
  try {
    selectText(ordinary, fixture, fixture.length);
    assert.equal(pressKey(ordinary, "Tab"), true);
    const saved = flush(ordinary, "ordinary-end-indent");
    assert.equal(saved.type, "snapshot");
    assert.ok(saved.source.includes("&#x20;"));
    assert.equal(
      ordinary.api.parse(saved.source).firstChild.firstChild.textContent,
      fixture + "    ",
    );
  } finally {
    ordinary.close();
  }
  const f = await setup(`- ${fixture}\n  next\n`);
  try {
    selectText(f, fixture, fixture.length);
    assert.equal(pressKey(f, "Tab"), true);
    const before = f.api.documentJSON();
    const result = flush(f, "trailing-indent");
    assert.equal(result.type, "snapshot", JSON.stringify(result));
    const paragraph = f.api.parse(result.source).firstChild.firstChild.firstChild;
    assert.equal(paragraph.firstChild.text, fixture + "    ");
    assert.equal(paragraph.child(1).type.name, "hardbreak");
    assert.equal(paragraph.child(1).attrs.isInline, true);
    assert.equal(paragraph.child(2).text, "next");
    assert.deepEqual(f.api.documentJSON(), before);
    f.win.scribbit.unlock();
    f.win.scribbit.undo();
    assert.equal(flush(f, "undo-indent").type, "snapshot");
  } finally {
    f.close();
  }
});

test("exploratory safety only: seeded edits either reopen safely or retain a guarded draft", async () => {
  const outcomes = { snapshots: 0, retained: 0, handledKeys: 0 };
  for (const source of [
    "- one\n- two\n",
    "3. one\n4. two\n",
    "- [ ] one\n- [x] two\n",
    "- one\n  1. two\n",
    "1. one\n   - two\n",
    "- **one** and `code`\n- [two](https://example.invalid)\n",
  ])
    for (let seed = 1; seed <= 4; seed++) {
      const f = await setup(source);
      let state = seed;
      const random = (limit) => {
        state = (Math.imul(state, 1664525) + 1013904223) >>> 0;
        return state % limit;
      };
      try {
        for (let step = 0; step < 18; step++) {
          const v = f.api.view(),
            positions = [];
          v.state.doc.descendants((node, pos) => {
            if (node.isText)
              for (let offset = 0; offset <= node.text.length; offset++)
                positions.push(pos + offset);
          });
          const position = positions.length
            ? positions[random(positions.length)]
            : 1;
          v.dispatch(
            v.state.tr.setSelection(
              v.state.selection.constructor.near(v.state.doc.resolve(position)),
            ),
          );
          const operation = [
            "Enter",
            "Tab",
            "ShiftTab",
            "Backspace",
            "Delete",
            "text",
          ][random(6)];
          if (operation === "text") type(f, "x");
          else if (
            pressKey(f, operation === "ShiftTab" ? "Tab" : operation, {
              shiftKey: operation === "ShiftTab",
            })
          )
            outcomes.handledKeys++;
          const before = f.api.documentJSON();
          const result = flush(f, `seed-${seed}-step-${step}`);
          if (result.type === "snapshot") {
            outcomes.snapshots++;
            if (Object.hasOwn(result, "source"))
              assert.ok(f.api.safeImport(result.source));
          } else {
            outcomes.retained++;
            assert.match(
              result.message,
              /(?:text|attribute|structure|child-count|trailing-whitespace) at \$/,
            );
            assert.deepEqual(f.api.documentJSON(), before);
          }
          f.win.scribbit.unlock();
          assert.equal(v.editable, true);
        }
      } finally {
        f.close();
      }
    }
  assert.ok(
    outcomes.snapshots > 0 && outcomes.handledKeys > 0,
  );
  await writeFile(
    "../../build/milkdown-seeded-list-outcomes.json",
    JSON.stringify(outcomes, null, 2) + "\n",
  );
});

test("splitting a restarted numbered list preserves both actual starting orders", async () => {
  const f = await setup("3. one\n4. two\n\nseparator\n\n9. three\n10. four\n");
  try {
    assert.equal(f.loaded.accepted, true);
    selectText(f, "three", 2);
    assert.equal(enter(f), true);
    const result = flush(f, "split-restarted-list");
    assert.equal(result.type, "snapshot", JSON.stringify(result));
    const reopened = await setup(result.source);
    try {
      assert.equal(reopened.loaded.accepted, true);
      const lists = [];
      reopened.api.view().state.doc.descendants((node) => {
        if (node.type.name === "ordered_list") {
          const items = [];
          node.forEach((item) => items.push(item.textContent));
          lists.push({ order: node.attrs.order, items });
        }
      });
      assert.deepEqual(lists, [
        { order: 3, items: ["one", "two"] },
        { order: 9, items: ["th", "ree", "four"] },
      ]);
    } finally {
      reopened.close();
    }
  } finally {
    f.close();
  }
});

test("actual block hover service cannot activate the floating handle while slash remains enabled", async () => {
  const f = await setup("- parent\n- child\n");
  try {
    const v = f.api.view();
    await new Promise((resolve) => f.win.requestAnimationFrame(resolve));
    await new Promise((resolve) => f.win.requestAnimationFrame(resolve));
    const handle = f.win.document
      .querySelector(".milkdown-block-handle .operation-item")
      ?.closest(".milkdown-block-handle");
    assert.ok(
      handle,
      "Upstream BlockEdit is still installed, not globally disabled",
    );
    assert.ok(
      v.state.plugins.some((plugin) => plugin.key.startsWith("CREPE_MENU")),
    );
    const ctx = f.api.crepe.editor.ctx;
    const original = ctx.get("blockConfig").filterNodes;
    const child = v.dom.querySelectorAll(".milkdown-list-item-block")[1];
    assert.ok(child);
    // JSDOM has no layout/hit-testing. Mock only geometry, leaving the actual
    // bundled pointer handler, target lookup/filter and provider intact.
    f.win.document.elementFromPoint = () => child;
    const originalCoords = v.posAtCoords;
    v.posAtCoords = () => ({ pos: 13, inside: 12 });
    let checks = 0;
    ctx.update("blockConfig", (config) => ({
      ...config,
      filterNodes: (pos, node) => {
        checks++;
        return original(pos, node);
      },
    }));
    const hover = async () => {
      v.dom.dispatchEvent(
        new f.win.MouseEvent("pointermove", {
          bubbles: true,
          clientX: 10,
          clientY: 10,
        }),
      );
      await new Promise((resolve) => setTimeout(resolve, 250));
    };
    await hover();
    assert.ok(checks > 0, "Actual service queried the configured filter");
    assert.equal(handle.dataset.show, "false");
    // Positive control: the same service/geometry must show a real handle when
    // targets are allowed; otherwise a permanently-hidden fixture proves nothing.
    ctx.update("blockConfig", (config) => ({
      ...config,
      filterNodes: () => true,
    }));
    await hover();
    assert.equal(handle.dataset.show, "true");
    ctx.update("blockConfig", (config) => ({
      ...config,
      filterNodes: original,
    }));
    await hover();
    assert.equal(handle.dataset.show, "false");
    v.posAtCoords = originalCoords;
    assert.equal(flush(f).type, "snapshot");
  } finally {
    f.close();
  }
});

test("slash menu still opens and runs real bullet, task and code-block actions", async () => {
  for (const [query, label, expected] of [
    ["/bullet", "Bullet List", "bullet_list"],
    ["/task", "Task List", "bullet_list"],
    ["/code", "Code", "code_block"],
  ]) {
    const f = await setup("");
    try {
      const v = f.api.view();
      v.focus();
      type(f, query);
      await new Promise((resolve) => setTimeout(resolve, 100));
      const menu = f.win.document.querySelector(".milkdown-slash-menu");
      assert.ok(menu);
      assert.equal(menu.dataset.show, "true", query);
      const item = [...menu.querySelectorAll(".menu-groups li")].find(
        (node) => node.textContent.trim() === label,
      );
      assert.ok(item, `Actual slash action ${label} is present`);
      item.dispatchEvent(
        new f.win.MouseEvent("pointerup", { bubbles: true, cancelable: true }),
      );
      assert.equal(v.state.doc.firstChild.type.name, expected);
      if (query === "/task")
        assert.equal(v.state.doc.firstChild.firstChild.attrs.checked, false);
      type(f, "created");
      const result = flush(f, `slash-${expected}`);
      assert.equal(result.type, "snapshot", JSON.stringify(result));
      assert.ok(result.source.includes("created"));
      assert.ok(
        [...f.win.document.querySelectorAll(".milkdown-block-handle")].every(
          (handle) => handle.dataset.show === "false",
        ),
      );
    } finally {
      f.close();
    }
  }
});

test("public image schema preserves independent attrs without enabling import", async () => {
  const f = await setup();
  try {
    // Shared, hand-authored expectations; these are proof-only, not claims of
    // must-save GUI support before native lifecycle/admission is enabled.
    const cases = fixtures.imageProof.map(fixture => [fixture.source, fixture.image]);
    for (const [source, expected] of cases) {
      const doc = f.api.parse(source), images = [];
      doc.descendants((node) => { if (node.type.name === 'image') images.push(node); });
      assert.equal(images.length, 1);
      assert.deepEqual({...images[0].attrs}, expected);
      assert.equal(images[0].type.spec.draggable, false);
      const serialized = f.api.crepe.editor.action(ctx => ctx.get('serializer')(doc));
      const reopened = f.api.parse(serialized), actual = [];
      reopened.descendants(node => { if (node.type.name === 'image') actual.push({...node.attrs}); });
      assert.deepEqual(actual, [expected]);
      assert.ok(f.api.sameExportDocument(doc.toJSON(), reopened.toJSON()));
      if (source.startsWith('- ')) {
        for (const tree of [doc, reopened]) {
          assert.equal(tree.firstChild.type.name, 'bullet_list');
          const paragraph = tree.firstChild.firstChild.firstChild;
          assert.equal(paragraph.firstChild.text, 'before');
          assert.equal(paragraph.firstChild.marks[0].type.name, 'strong');
          assert.equal(paragraph.lastChild.text, 'after');
          assert.equal(paragraph.lastChild.marks[0].type.name, 'emphasis');
        }
      }
      assert.throws(() => f.api.safeImport(source), /containing images/);
    }
    assert.throws(() => f.api.safeImport('![ref][id]\n\n[id]: Note.assets/a.png\n'), /Reference-style images/);
  } finally { f.close(); }
});
test("image title parser does not copy alt and preview capabilities never serialize", async () => {
  const f = await setup();
  try {
    const v = f.api.view(), schema = v.state.schema;
    const parseAttrs = schema.nodes.image.spec.parseDOM[0].getAttrs;
    const element = f.win.document.createElement('img');
    element.setAttribute('src', 'Note.assets/a.png'); element.setAttribute('alt', 'not a title');
    assert.deepEqual({...parseAttrs(element)}, {src:'Note.assets/a.png',alt:'not a title',title:''});
    const node = schema.nodes.image.create({src:'Note.assets/a.png',alt:'Visible alt',title:'Saved title'});
    const preview = f.api.imagePreview(node, 'scribbit-asset://preview/12345678-abcd-4abc-8def-123456789abc');
    assert.match(preview.dom.querySelector('img').src, /^scribbit-asset:/);
    preview.dom.querySelector('img').dispatchEvent(new f.win.Event('error'));
    assert.equal(preview.dom.querySelector('img'), null);
    assert.equal(preview.dom.textContent, 'Visible alt');
    assert.equal(node.attrs.src, 'Note.assets/a.png');
    const clipboard = schema.nodes.image.spec.toDOM(node);
    assert.equal(clipboard[1].src, 'Note.assets/a.png');
    assert.ok(!JSON.stringify(clipboard).includes('scribbit-asset:'));
    const doc = schema.nodes.doc.create(null, schema.nodes.paragraph.create(null, node));
    const markdown = f.api.crepe.editor.action(ctx => ctx.get('serializer')(doc));
    assert.ok(!markdown.includes('scribbit-asset:'));
    assert.match(markdown, /Visible alt/);
    assert.equal(f.api.imagePreview(node, 'https://example.invalid/x').dom.querySelector('img'), null);
    assert.equal(f.api.imagePreview(node).dom.getAttribute('aria-label'), 'Image unavailable: Visible alt');
  } finally { f.close(); }
});
test("HTML images without src are rejected atomically before schema stripping", async () => {
  const f = await setup('Keep this\n');
  try {
    const v = f.api.view(), before = v.state.doc;
    for (const html of ['<p>lost<img alt="missing"></p>', '<p>lost<picture><source srcset="x"></picture></p>', '<p>lost<svg><image href="x"/></svg></p>', '<p>lost</p><template><IMG src="x"></template>']) {
      pasteFormats(f, {'text/html':html,'text/plain':'lost'});
      assert.ok(v.state.doc.eq(before));
      assert.match(f.messages.findLast(m => m.type === 'error').message, /not supported/);
    }
  } finally { f.close(); }
});

test("image commands cannot insert unsaveable refs before lifecycle enablement", async () => {
  const f = await setup('Keep text\n');
  try {
    const v = f.api.view(), before = v.state.doc;
    f.api.crepe.editor.action(ctx => ctx.get('commands').call('InsertImage', {src:'Note.assets/x.png',alt:'x'}));
    assert.ok(v.state.doc.eq(before));
    assert.match(f.messages.findLast(m => m.type === 'error').message, /Nothing was inserted/);
    assert.equal(flush(f).type, 'snapshot');
  } finally { f.close(); }
});
test("actual copy event uses stored relative src not image NodeView capability DOM", async () => {
  const f = await setup();
  try {
    const v = f.api.view(), schema = v.state.schema;
    const image = schema.nodes.image.create({src:'Original.assets/a.png',alt:'Accessible alt',title:'Independent title'});
    // Test-only fixture hydration bypasses disabled production admission, so the
    // public clipboard boundary can be proven before import is ever enabled.
    v.updateState(v.state.constructor.create({schema, plugins:v.state.plugins,
      doc:schema.nodes.doc.create(null,schema.nodes.paragraph.create(null,image))}));
    const capability = 'scribbit-asset://preview/12345678-abcd-4abc-8def-123456789abc';
    const preview = f.api.imagePreview(image, capability);
    v.dom.querySelector('.scribbit-image').replaceChildren(preview.dom.firstChild);
    v.dispatch(v.state.tr.setSelection(v.state.selection.constructor.create(v.state.doc,1,2)));
    const formats = {}, event = new f.win.Event('copy',{bubbles:true,cancelable:true});
    Object.defineProperty(event,'clipboardData',{value:{clearData(){},setData:(kind,value)=>{formats[kind]=value;}}});
    v.dom.dispatchEvent(event);
    assert.match(formats['text/html'], /src="Original.assets\/a.png"/);
    assert.match(formats['text/html'], /alt="Accessible alt"/);
    assert.match(formats['text/html'], /title="Independent title"/);
    assert.ok(!formats['text/html'].includes('scribbit-asset:'));
    assert.equal(formats['text/plain'], 'Accessible alt');
    assert.ok(!JSON.stringify(f.api.documentJSON()).includes('scribbit-asset:'));
  } finally { f.close(); }
});

const imageSource = 'Original.assets/' + 'a'.repeat(64) + '.png';
const imageCapability = 'scribbit-asset://preview/12345678-abcd-4abc-8def-123456789abc';
test('same-note text-only copy and paste never include neighboring image previews', async () => {
  for (const source of [
    `before **target** after ![nearby](${imageSource})\n`,
    `![nearby](${imageSource}) before **target** after\n`,
    `- **target**\n- ![nearby](${imageSource})\n`,
    `![nearby](${imageSource})\n\n\`\`\`text\ntarget\n\`\`\`\n`,
  ]) {
    const f=await setup(source,{imagesEnabled:true});
    try {
      const v=f.api.view();
      f.win.scribbit.imagePreviews({generation:'generation-1',previews:{[imageSource]:imageCapability}});
      selectWord(f,'target');
      const formats={}, copy=new f.win.Event('copy',{bubbles:true,cancelable:true});
      Object.defineProperty(copy,'clipboardData',{value:{
        clearData(){}, setData:(kind,value)=>{formats[kind]=value;},
      }});
      v.dom.dispatchEvent(copy);
      assert.equal(formats['text/plain'],'target');
      assert.ok(formats['text/html']);
      assert.doesNotMatch(formats['text/html'], /<(img|picture|svg|image)\b|scribbit-asset:/i);
      const before=v.state.doc;
      pasteFormats(f,formats);
      assert.ok(v.state.doc.eq(before),formats['text/html']);
      assert.equal(f.messages.some(m=>m.type==='error'),false);
      assert.equal(imageNodes(f).length,1);
      assert.equal(flush(f).type,'snapshot');
    } finally {f.close();}
  }
});
function imageNodes(f) {
  const images = [];
  f.api.view().state.doc.descendants(node => { if (node.type.name === 'image') images.push({...node.attrs}); });
  return images;
}
function copySelection(f) {
  const formats={},event=new f.win.Event('copy',{bubbles:true,cancelable:true});
  Object.defineProperty(event,'clipboardData',{value:{clearData(){},setData:(kind,value)=>{formats[kind]=value;}}});
  f.api.view().dom.dispatchEvent(event);
  return formats;
}
function selectImage(f) {
  let position;
  f.api.view().state.doc.descendants((node,pos)=>{if(position == null&&node.type.name==='image')position=pos;});
  const v=f.api.view();v.dispatch(v.state.tr.setSelection(f.api.NodeSelection.create(v.state.doc,position)));
}
test('same-live-note image copy pastes retained attrs only after native verification with one Undo and save parity',async()=>{
  for(const viaHTML of [false,true]) {
    const f=await setup(`before ![猫](${imageSource} "independent title") after\n`,{imagesEnabled:true});
    try {
      const v=f.api.view();selectImage(f);
      const formats=copySelection(f);
      assert.match(formats['text/html'],/data-scribbit-image-copy/);
      assert.ok(!formats['text/html'].includes('scribbit-asset:'));
      if(viaHTML)delete formats['application/x-scribbit-image-copy'];
      selectText(f,'after',5);
      const before=v.state.doc;
      pasteFormats(f,formats);
      assert.ok(v.state.doc.eq(before),'must wait for native file authority');
      const request=f.messages.findLast(m=>m.type==='imagePreflight');
      assert.equal(request.origin,'sameNote');assert.deepEqual(Array.from(request.references),[imageSource]);
      assert.equal(finishImage(f,request.id),true);
      assert.deepEqual(imageNodes(f),[
        {src:imageSource,alt:'猫',title:'independent title'},
        {src:imageSource,alt:'猫',title:'independent title'},
      ]);
      const snapshot=flush(f);assert.equal(snapshot.type,'snapshot',JSON.stringify(snapshot));
      const reopened=f.api.parse(snapshot.source),images=[];
      reopened.descendants(node=>{if(node.type.name==='image')images.push({...node.attrs});});
      assert.deepEqual(images,imageNodes(f));
      f.win.scribbit.unlock();f.win.scribbit.undo();assert.ok(v.state.doc.eq(before));
      f.win.scribbit.redo();assert.equal(imageNodes(f).length,2);
    }finally{f.close();}
  }
});
test('same-note image clipboard preserves adjacent formatted text and ignores supplied image HTML payload',async()=>{
  const f=await setup(`**before** ![alt](${imageSource} "title") after\n`,{imagesEnabled:true});
  try {
    const v=f.api.view();
    v.dispatch(v.state.tr.setSelection(v.state.selection.constructor.create(v.state.doc,1,v.state.doc.content.size-1)));
    const formats=copySelection(f),before=v.state.doc;
    // Even a known nonce can select only the retained Slice, never a supplied path.
    formats['text/html']='<p>injected<img src="file:///secret.png"></p>';
    selectText(f,'after',5);pasteFormats(f,formats);
    const id=f.messages.findLast(m=>m.type==='imagePreflight').id;
    assert.equal(finishImage(f,id),true);
    assert.equal(imageNodes(f).length,2);
    assert.ok(!v.state.doc.textContent.includes('injected'));
    assert.equal(v.state.doc.firstChild.child(0).marks[0].type.name,'strong');
    const saved=flush(f);assert.equal(saved.type,'snapshot',JSON.stringify(saved));
    f.win.scribbit.unlock();f.win.scribbit.undo();assert.ok(v.state.doc.eq(before));
  }finally{f.close();}
});
test('foreign stale forged missing and cancelled same-note image pastes fail atomically',async()=>{
  const f=await setup(`![alt](${imageSource}) target\n`,{imagesEnabled:true});
  try {
    const v=f.api.view();selectImage(f);const formats=copySelection(f);
    selectText(f,'target',6);
    for(const reason of ['missing','cancel']) {
      const before=v.state.doc;pasteFormats(f,formats);
      const id=f.messages.findLast(m=>m.type==='imagePreflight').id;
      if(reason==='missing')f.win.scribbit.imageFailed({generation:'generation-1',id,message:'Missing or unauthorized copied asset'});
      else f.win.scribbit.cancelImageImport();
      assert.equal(finishImage(f,id),false);assert.ok(v.state.doc.eq(before));
    }
    const foreign=await setup(`![alt](${imageSource}) target\n`,{imagesEnabled:true});
    try {
      const before=foreign.api.view().state.doc;pasteFormats(foreign,formats);
      assert.ok(foreign.api.view().state.doc.eq(before));
      assert.equal(foreign.messages.some(m=>m.type==='imagePreflight'),false);
    }finally{foreign.close();}
    f.win.scribbit.load({generation:'generation-2',source:`![alt](${imageSource}) target\n`,imagesEnabled:true,readOnly:false});
    const before=v.state.doc;
    pasteFormats(f,formats);assert.ok(v.state.doc.eq(before));assert.equal(f.api.imageImport.pending(),false);
    pasteFormats(f,{'text/html':`<img src="${imageSource}" data-scribbit-image-copy="${'a'.repeat(64)}">`});
    assert.ok(v.state.doc.eq(before));assert.equal(f.api.imageImport.pending(),false);
  }finally{f.close();}
});
test('copy then delete, and cut, can paste the image back after native verification',async()=>{
  for(const mode of ['copyDelete','cut']) {
    const f=await setup(`![alt](${imageSource} "title") target\n`,{imagesEnabled:true});
    try {
      const v=f.api.view();selectImage(f);
      let formats;
      if(mode==='cut') {
        formats={};const cut=new f.win.Event('cut',{bubbles:true,cancelable:true});
        Object.defineProperty(cut,'clipboardData',{value:{clearData(){},setData:(kind,value)=>{formats[kind]=value;}}});
        v.dom.dispatchEvent(cut);
        assert.ok(cut.defaultPrevented);
        assert.match(formats['text/html'],/data-scribbit-image-copy/);
      } else {
        formats=copySelection(f);v.dispatch(v.state.tr.deleteSelection());
      }
      assert.equal(imageNodes(f).length,0,'image removed from the note');
      selectText(f,'target',6);const before=v.state.doc;
      pasteFormats(f,formats);
      assert.ok(v.state.doc.eq(before),'waits for native verification');
      const request=f.messages.findLast(m=>m.type==='imagePreflight');
      assert.equal(request.origin,'sameNote');assert.deepEqual(Array.from(request.references),[imageSource]);
      assert.equal(finishImage(f,request.id),true);
      assert.deepEqual(imageNodes(f),[{src:imageSource,alt:'alt',title:'title'}]);
      assert.equal(f.messages.some(m=>m.type==='error'),false,JSON.stringify(f.messages.filter(m=>m.type==='error')));
      const saved=flush(f);assert.equal(saved.type,'snapshot',JSON.stringify(saved));
    }finally{f.close();}
  }
});
test('cut without images keeps the default ProseMirror behavior',async()=>{
  const f=await setup(`![alt](${imageSource}) plain words\n`,{imagesEnabled:true});
  try {
    const v=f.api.view();selectWord(f,'words');
    const cut=new f.win.Event('cut',{bubbles:true,cancelable:true});
    Object.defineProperty(cut,'clipboardData',{value:{clearData(){},setData(){}}});
    v.dom.dispatchEvent(cut);
    assert.equal(f.messages.some(m=>m.type==='error'),false);
    assert.equal(imageNodes(f).length,1);
  }finally{f.close();}
});
function finishImage(f,id,extra={}) {
  return f.win.scribbit.imageComplete({id,generation:'generation-1',source:imageSource,previews:{[imageSource]:imageCapability},...extra});
}
function selectWord(f,word) {
  selectText(f,word);
  const v = f.api.view(), from = v.state.selection.from;
  v.dispatch(v.state.tr.setSelection(v.state.selection.constructor.create(v.state.doc,from,from+word.length)));
}
test('enabled managed images preserve independent attrs, missing references and unchanged bytes authority', async () => {
  const source = '- **before** ![猫](Original.assets/' + 'a'.repeat(64) + '.png "separate title") *after*\r\n';
  const f = await setup(source,{imagesEnabled:true});
  try {
    assert.equal(f.loaded.accepted,true,JSON.stringify(f.loaded));
    assert.deepEqual(imageNodes(f),[{src:imageSource,alt:'猫',title:'separate title'}]);
    assert.ok(f.win.document.querySelector('.scribbit-image.unavailable'));
    const unchanged = flush(f);
    assert.equal(unchanged.type,'snapshot'); assert.equal(unchanged.source,undefined);
    f.win.scribbit.unlock(); selectText(f,'after',5); type(f,' text');
    const edited = flush(f);
    assert.equal(edited.type,'snapshot',JSON.stringify(edited));
    assert.ok(edited.source.includes(imageSource));
    assert.ok(!edited.source.includes('scribbit-asset:'));
    const parsed = f.api.parse(edited.source), actual=[];
    parsed.descendants(node=>{if(node.type.name==='image')actual.push({...node.attrs});});
    assert.deepEqual(actual,[{src:imageSource,alt:'猫',title:'separate title'}]);
  } finally {f.close();}
});
test('pending insertion maps original selection, ignores caret movement and forms one history step', async () => {
  const f = await setup('before target after\n',{imagesEnabled:true});
  try {
    const v=f.api.view(); selectWord(f,'target');
    const id=f.win.scribbit.beginImageImport();
    assert.equal(typeof id,'string'); assert.equal(v.state.doc.textContent,'before target after');
    assert.ok(f.win.document.querySelector('.scribbit-image-pending'));
    assert.ok(!JSON.stringify(f.api.documentJSON()).includes('Importing'));
    v.dispatch(v.state.tr.insertText('prefix ',1));
    selectText(f,'after',5); type(f,' suffix');
    assert.equal(finishImage(f,id),true);
    assert.equal(v.state.doc.textContent,'prefix before  after suffix');
    assert.equal(imageNodes(f).length,1);
    assert.equal(f.win.document.querySelector('.scribbit-image-pending'),null);
    assert.equal(v.dom.querySelector('.scribbit-image img').getAttribute('src'),imageCapability);
    f.win.scribbit.undo();
    assert.equal(imageNodes(f).length,0); assert.equal(v.state.doc.textContent,'prefix before target after suffix');
    f.win.scribbit.redo(); assert.equal(imageNodes(f).length,1);
    const result=flush(f); assert.equal(result.type,'snapshot',JSON.stringify(result));
    assert.ok(result.source.includes(imageSource)); assert.ok(!result.source.includes('scribbit-asset:'));
    assert.equal(finishImage(f,id),false); assert.equal(imageNodes(f).length,1);
  } finally {f.close();}
});
test('target changes, pending Undo, readonly and note changes cancel imports without late mutation', async () => {
  for(const action of ['edit','delete','undo','readonly','load','clear']) {
    const f=await setup('keep target text\n',{imagesEnabled:true});
    try {
      const v=f.api.view(); selectWord(f,'target');
      const id=f.win.scribbit.beginImageImport();
      if(action==='edit')v.dispatch(v.state.tr.insertText('X',v.state.selection.from+1));
      if(action==='delete')v.dispatch(v.state.tr.delete(v.state.selection.from,v.state.selection.to));
      if(action==='undo')f.win.scribbit.undo();
      if(action==='readonly'){f.win.scribbit.readOnly(true);assert.equal(finishImage(f,id),false);}
      if(action==='load')f.win.scribbit.load({generation:'generation-2',source:'Other note\n',readOnly:false,imagesEnabled:true});
      if(action==='clear')f.win.scribbit.clear('generation-1');
      await new Promise(resolve=>setTimeout(resolve,0));
      assert.equal(f.api.imageImport.pending(),false,action);
      assert.equal(finishImage(f,id),false,action);
      assert.equal(imageNodes(f).length,0,action);
      if(['undo','readonly'].includes(action))assert.equal(v.state.doc.textContent,'keep target text');
    }finally{f.close();}
  }
});
test('pending import blocks snapshots and concurrent requests; failure retains exact text and selection', async () => {
  const f=await setup('keep target text\n',{imagesEnabled:true});
  try {
    const v=f.api.view();selectWord(f,'target');
    const selection={from:v.state.selection.from,to:v.state.selection.to};
    const id=f.win.scribbit.beginImageImport();
    assert.equal(f.win.scribbit.beginImageImport(),null);
    assert.equal(flush(f).type,'flushError');
    assert.match(f.messages.findLast(m=>m.type==='flushError').message,/Finish or cancel/);
    assert.equal(f.win.scribbit.imageFailed({generation:'wrong',id,message:'fail'}),false);
    assert.equal(f.api.imageImport.pending(),true);
    assert.equal(f.win.scribbit.imageFailed({generation:'generation-1',id,message:'Synthetic import failure'}),true);
    assert.equal(v.state.doc.textContent,'keep target text');
    assert.equal(v.state.selection.from,selection.from);assert.equal(v.state.selection.to,selection.to);
    assert.equal(flush(f).type,'snapshot');
  }finally{f.close();}
});
test('file paste encodes only after native preflight and never puts bytes in document snapshots', async () => {
  const f=await setup('target\n',{imagesEnabled:true});
  try {
    const v=f.api.view(), file=new f.win.File([new Uint8Array([1,2,3,4])],'synthetic.png',{type:'image/png'});
    const event=new f.win.Event('paste',{bubbles:true,cancelable:true});
    Object.defineProperty(event,'clipboardData',{value:{files:[file],getData:()=>''}});
    v.dom.dispatchEvent(event);
    const request=f.messages.findLast(m=>m.type==='imagePreflight');
    assert.ok(request?.id);assert.equal(f.messages.some(m=>m.type==='imageBytes'),false);
    f.win.scribbit.imagePreflight({generation:'generation-1',id:request.id,accepted:true});
    for(let i=0;i<100&&!f.messages.some(m=>m.type==='imageBytes');i++)await new Promise(r=>setTimeout(r,2));
    const message=f.messages.findLast(m=>m.type==='imageBytes');
    assert.equal(message.bytes,'AQIDBA==');assert.equal(message.encodedSize,4);
    assert.ok(!JSON.stringify(f.api.documentJSON()).includes('AQIDBA=='));
    f.win.scribbit.cancelImageImport();assert.equal(finishImage(f,request.id),false);
  }finally{f.close();}
});
test('event-owned image file wins over accompanying image HTML through FileList or public items', async () => {
  for (const representation of ['files', 'items']) {
    const f = await setup('keep target\n', {imagesEnabled:true});
    try {
      const v=f.api.view(), before=v.state.doc;
      const file=new f.win.File([new Uint8Array([1,2,3,4])], 'synthetic.png', {type:'image/png'});
      const event=new f.win.Event('paste', {bubbles:true,cancelable:true});
      Object.defineProperty(event,'clipboardData',{value:{
        files:representation === 'files' ? [file] : [],
        items:[{kind:'string', getAsFile:()=>null},{kind:'file',getAsFile:()=>file}],
        getData:kind=>kind === 'text/html' ? '<p>do not insert<img src="https://example.invalid/private.png"></p>' : 'do not insert',
      }});
      v.dom.dispatchEvent(event);
      const request=f.messages.findLast(m=>m.type==='imagePreflight');
      assert.ok(request?.id,representation);
      assert.equal(f.messages.some(m=>m.type==='error'),false,representation);
      assert.ok(v.state.doc.eq(before));
      assert.equal(imageNodes(f).length,0);
      assert.equal(f.messages.some(m=>m.type==='imageBytes'),false);
      f.win.scribbit.imagePreflight({generation:'generation-1',id:request.id,accepted:true});
      for(let i=0;i<100&&!f.messages.some(m=>m.type==='imageBytes');i++)await new Promise(r=>setTimeout(r,2));
      assert.equal(f.messages.findLast(m=>m.type==='imageBytes')?.bytes,'AQIDBA==');
      assert.equal(finishImage(f,request.id),true);
      assert.equal(imageNodes(f).length,1);
      assert.equal(v.state.doc.textContent,'keep target');
      assert.ok(!JSON.stringify(f.api.documentJSON()).includes('example.invalid'));
    } finally {f.close();}
  }
});
test('unavailable or multiple public clipboard file items reject atomically without HTML fallback', async () => {
  for (const files of [ [null], [null, null] ]) {
    const f=await setup('keep text\n',{imagesEnabled:true});
    try {
      const v=f.api.view(), before=v.state.doc;
      const event=new f.win.Event('paste',{bubbles:true,cancelable:true});
      Object.defineProperty(event,'clipboardData',{value:{
        files:[],items:files.map(file=>({kind:'file',getAsFile:()=>file})),
        getData:kind=>kind === 'text/html' ? '<p>do not insert</p>' : 'do not insert',
      }});
      v.dom.dispatchEvent(event);
      assert.ok(v.state.doc.eq(before));
      assert.equal(f.messages.some(m=>m.type==='imagePreflight'),false);
      assert.match(f.messages.findLast(m=>m.type==='error')?.message,/Nothing was inserted/);
    } finally {f.close();}
  }
});
test('managed admission rejects hostile attrs/references and source-copy analysis follows current AST', async () => {
  const f=await setup('text\n',{imagesEnabled:true});
  try {
    for(const src of ['https://example.invalid/x.png','data:image/png;base64,AA','../x.png','Note.assets%2foutside/'+'b'.repeat(64)+'.png',imageCapability]) {
      assert.throws(()=>f.api.safeImport(`![alt](${src})`));
    }
    assert.deepEqual(Array.from(f.api.analyzeImages(`![one](${imageSource})\n`)),[imageSource]);
    const other='Other.assets/'+'b'.repeat(64)+'.png';
    assert.deepEqual(Array.from(f.api.analyzeImages(`![two](${other})\n`)),[other]);
    assert.throws(()=>f.api.analyzeImages('![ref][id]\n\n[id]: '+imageSource),/Reference-style/);
    assert.throws(()=>f.api.analyzeImages('<img src="'+imageSource+'">'),/HTML images/);
    const v=f.api.view(),before=v.state.doc;
    v.dispatch(v.state.tr.insert(1,v.state.schema.nodes.image.create({src:imageSource,alt:'x'.repeat(8193)})));
    assert.ok(v.state.doc.eq(before));
  }finally{f.close();}
});

test('image descriptions preserve titles and have independent Undo history', async () => {
  const f=await setup(`![old](${imageSource} "keep title")\n`,{imagesEnabled:true});
  try{
    const v=f.api.view();let position;
    v.state.doc.descendants((node,pos)=>{if(node.type.name==='image')position=pos;});
    v.dispatch(v.state.tr.setSelection(f.api.NodeSelection.create(v.state.doc,position)));
    const selected=f.win.scribbit.selectedImage();
    assert.equal(f.win.scribbit.describeImage({...selected,alt:'new 猫 description'}),true);
    assert.deepEqual(imageNodes(f),[{src:imageSource,alt:'new 猫 description',title:'keep title'}]);
    assert.equal(f.win.scribbit.describeImage({...selected,alt:'stale'}),false);
    f.win.scribbit.undo();assert.equal(imageNodes(f)[0].alt,'old');
    f.win.scribbit.redo();assert.equal(imageNodes(f)[0].alt,'new 猫 description');
    const result=flush(f);assert.equal(result.type,'snapshot',JSON.stringify(result));
    assert.ok(result.source.includes('keep title'));
  }finally{f.close();}
});
test('import cancellation before FileReader completion releases bytes and keeps selected content', async () => {
  const f=await setup('target\n',{imagesEnabled:true});
  try{
    selectWord(f,'target');
    const input=new f.win.File([new Uint8Array(1000)],'input.png',{type:'image/png'});
    const id=f.api.imageImport.start(input);
    f.win.scribbit.imagePreflight({id,generation:'generation-1',accepted:true});
    f.win.scribbit.cancelImageImport();
    await new Promise(r=>setTimeout(r,30));
    assert.equal(f.messages.some(m=>m.type==='imageBytes'),false);
    assert.equal(f.api.view().state.doc.textContent,'target');
    assert.equal(finishImage(f,id),false);
  }finally{f.close();}
});
test('oversized/multiple paste and pending new-reference transactions are rejected before mutation', async () => {
  const f=await setup('target\n',{imagesEnabled:true});
  try{
    const v=f.api.view(),before=v.state.doc;
    assert.equal(f.api.imageImport.start({size:16*1024*1024+1,type:'image/png'}),null);
    assert.equal(f.messages.some(m=>m.type==='imagePreflight'),false);
    const id=f.win.scribbit.beginImageImport();
    const node=v.state.schema.nodes.image.create({src:imageSource});
    v.dispatch(v.state.tr.insert(1,node));
    assert.ok(v.state.doc.eq(before));
    assert.equal(f.api.imageImport.pending(),true);
    f.win.scribbit.cancelImageImport();
    assert.equal(finishImage(f,id),false);
  }finally{f.close();}
});
test('externally over-limit notes retain refs and ordinary text edits; new import fails safely', async () => {
  const refs=Array.from({length:51},(_,index)=>'Many.assets/'+index.toString(16).padStart(64,'0')+'.png');
  const f=await setup(refs.map(src=>`![](${src})`).join(' ')+' text\n',{imagesEnabled:true});
  try{
    assert.equal(f.loaded.accepted,true,JSON.stringify(f.loaded));
    selectText(f,'text',4);type(f,' edited');
    const id=f.win.scribbit.beginImageImport();
    assert.equal(finishImage(f,id),false);
    assert.equal(imageNodes(f).length,51);
    const result=flush(f);assert.equal(result.type,'snapshot',JSON.stringify(result));
    assert.ok(result.source.includes('edited'));
    for(const ref of refs)assert.ok(result.source.includes(ref));
  }finally{f.close();}
});
test('recovery installs fresh capabilities without putting them in canonical state or copy HTML', async () => {
  const f=await setup(`![alt](${imageSource} "title")\n`,{imagesEnabled:true,previews:{[imageSource]:imageCapability}});
  try{
    const document=f.api.documentJSON(), nextCapability='scribbit-asset://preview/aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee';
    f.win.scribbit.restore({generation:'generation-2',document,revision:7,imagesEnabled:true,previews:{[imageSource]:nextCapability}});
    assert.equal(f.api.view().dom.querySelector('.scribbit-image img').getAttribute('src'),nextCapability,f.api.view().dom.innerHTML);
    assert.deepEqual(imageNodes(f),[{src:imageSource,alt:'alt',title:'title'}]);
    assert.ok(!JSON.stringify(f.api.documentJSON()).includes('scribbit-asset:'));
    assert.equal(finishImage(f,'stale',{previews:{}}),false);
    assert.equal(f.api.view().dom.querySelector('.scribbit-image img').getAttribute('src'),nextCapability,f.api.view().dom.innerHTML);
    const result=f.api.currentSnapshot(null);
    assert.ok(result.source.includes(imageSource));assert.ok(!result.source.includes('scribbit-asset:'));
  }finally{f.close();}
});
test('image-rich HTML is still rejected atomically when managed images are enabled', async () => {
  const f=await setup(`![alt](${imageSource}) text\n`,{imagesEnabled:true});
  try{
    const v=f.api.view(),before=v.state.doc;
    pasteFormats(f,{'text/html':`<p>partial<img src="${imageSource}"></p>`,'text/plain':'partial'});
    assert.ok(v.state.doc.eq(before));
    assert.match(f.messages.findLast(m=>m.type==='error').message,/not supported/);
  }finally{f.close();}
});

test('description edits either prove exact independent attrs saveable or reject before mutation', async () => {
  for(const alt of ['quotes " and \\ [brackets] 猫','line\nbreak',' trailing ']) {
    const f=await setup(`![old](${imageSource} "title")\n`,{imagesEnabled:true});
    try{
      const v=f.api.view();let position;
      v.state.doc.descendants((node,pos)=>{if(node.type.name==='image')position=pos;});
      v.dispatch(v.state.tr.setSelection(f.api.NodeSelection.create(v.state.doc,position)));
      const before=v.state.doc, selected=f.win.scribbit.selectedImage();
      const accepted=f.win.scribbit.describeImage({...selected,alt});
      if(accepted) {
        assert.equal(imageNodes(f)[0].alt,alt);assert.equal(imageNodes(f)[0].title,'title');
        const result=flush(f);assert.equal(result.type,'snapshot',JSON.stringify(result));
        const attrs=[];f.api.parse(result.source).descendants(node=>{if(node.type.name==='image')attrs.push({...node.attrs});});
        assert.deepEqual(attrs,[{src:imageSource,alt,title:'title'}]);
      }else assert.ok(v.state.doc.eq(before));
      if(alt.startsWith('quotes'))assert.equal(accepted,true);
    }finally{f.close();}
  }
});

test('image preflight rejects code-block targets before authorization or byte reads', async () => {
  const f=await setup('```text\ntarget\n```\n',{imagesEnabled:true});
  try{
    selectText(f,'target');
    const before=f.api.view().state.doc;
    assert.equal(f.win.scribbit.beginImageImport(),null);
    assert.ok(f.api.view().state.doc.eq(before));
    assert.equal(f.messages.some(m=>m.type==='imagePreflight'),false);
    assert.match(f.messages.findLast(m=>m.type==='error').message,/outside the code block/);
  }finally{f.close();}
});

test('offscreen previews release DOM image sources and preserve measured geometry without touching canonical attrs', async () => {
  const f=await setup(`![alt](${imageSource})\n`,{imagesEnabled:true,previews:{[imageSource]:imageCapability}});
  try{
    const root=f.api.view().dom,container=root.querySelector('.scribbit-image-view'),image=container.querySelector('.scribbit-image img');
    Object.defineProperties(image,{complete:{value:true},naturalWidth:{value:1600},naturalHeight:{value:800}});
    image.dispatchEvent(new f.win.Event('load'));
    const before=JSON.stringify(f.api.documentJSON());
    const observer=f.win.imageObserverFixtures.find(item=>item.target===container);
    assert.ok(observer);
    observer.callback([{target:container,isIntersecting:false}]);
    assert.equal(container.querySelector('.scribbit-image img'),null);
    assert.equal(container.querySelector('.deferred').style.aspectRatio,'1600 / 800');
    assert.equal(JSON.stringify(f.api.documentJSON()),before);
    observer.callback([{target:container,isIntersecting:true}]);
    const restored=container.querySelector('.scribbit-image img');
    assert.equal(restored.getAttribute('src'),imageCapability);
    assert.equal(restored.width,1600);assert.equal(restored.height,800);
    assert.equal(JSON.stringify(f.api.documentJSON()),before);
    f.win.scribbit.clear('generation-1');assert.equal(observer.disconnected,true);
  }finally{f.close();}
});
test('image preflight preserves active composition and does not authorize input', async () => {
  const f=await setup('composition target\n',{imagesEnabled:true});
  try{
    const v=f.api.view();Object.defineProperty(v,'composing',{configurable:true,get:()=>true});
    assert.equal(f.win.scribbit.beginImageImport(),null);
    assert.equal(f.messages.some(m=>m.type==='imagePreflight'),false);
    assert.equal(v.state.doc.textContent,'composition target');
    delete v.composing;
  }finally{f.close();}
});

test('literal typed image syntax keeps its final character instead of a rejected image input rule swallowing it', async () => {
  for(const imagesEnabled of [false,true]) {
    const prefix='![alt](https://example.invalid/screenshot.png',f=await setup(prefix,{imagesEnabled});
    try{
      const v=f.api.view();selectText(f,'screenshot.png','screenshot.png'.length);
      const {from,to}=v.state.selection;let handled=false;
      v.someProp('handleTextInput',handler=>{if(handler(v,from,to,')',()=>v.state.tr.insertText(')',from,to))){handled=true;return true;}});
      if(!handled)v.dispatch(v.state.tr.insertText(')',from,to));
      assert.equal(v.state.doc.textContent,prefix+')');assert.equal(imageNodes(f).length,0);
      const result=flush(f);assert.equal(result.type,'snapshot',JSON.stringify(result));
      assert.equal(f.messages.some(message=>message.type==='imagePreflight'),false);
    }finally{f.close();}
  }
});

test('a transient settlement lock and refused flush do not silently cancel a pending import', async () => {
  const f=await setup('target\n',{imagesEnabled:true});
  try{
    const id=f.win.scribbit.beginImageImport();
    f.win.scribbit.readOnly(true);
    assert.equal(f.api.imageImport.pending(),true);
    assert.equal(flush(f).type,'flushError');
    assert.equal(f.api.imageImport.pending(),true);
    f.win.scribbit.readOnly(false);
    assert.equal(finishImage(f,id),true);
    assert.equal(imageNodes(f).length,1);
  }finally{f.close();}
});

test('selected images stay non-draggable and suppress native image-address context menus', async () => {
  const f=await setup(`![alt](${imageSource})\n`,{imagesEnabled:true,previews:{[imageSource]:imageCapability}});
  try{
    const v=f.api.view();let position;
    v.state.doc.descendants((node,pos)=>{if(node.type.name==='image')position=pos;});
    v.dispatch(v.state.tr.setSelection(f.api.NodeSelection.create(v.state.doc,position)));
    const container=v.dom.querySelector('.scribbit-image-view');
    assert.equal(container.draggable,false);assert.equal(container.querySelector('img').draggable,false);
    for(const type of ['contextmenu','dragstart']) {
      const event=new f.win.Event(type,{bubbles:true,cancelable:true});container.querySelector('img').dispatchEvent(event);
      assert.equal(event.defaultPrevented,true,type);
    }
    assert.equal(imageNodes(f)[0].src,imageSource);
  }finally{f.close();}
});

test('opaque HTML and CSS resource syntax is refused rather than misclassified as an image-free portable copy', async () => {
  const f=await setup('plain\n',{imagesEnabled:true});
  try{
    for(const source of ['<div style="background-image:url(Original.assets/x.png)">text</div>',
                         '<table background="Original.assets/x.png"><tr><td>text</td></tr></table>',
                         '<input type="image" src="Original.assets/x.png">', '<b>opaque source HTML</b>']) {
      assert.throws(()=>f.api.analyzeImages(source),/trustworthy image-copy analysis|HTML images/);
    }
    assert.deepEqual(Array.from(f.api.analyzeImages('<br>\n')),[]);
    assert.deepEqual(Array.from(f.api.analyzeImages('```html\n<img src="literal-only">\n```\n')),[]);
  }finally{f.close();}
});
test('bold or link across an image stays saveable and round-trips its marks', async () => {
  for (const mark of ['strong','link']) {
    const f=await setup(`before ![alt](${imageSource} "title") after\n`,{imagesEnabled:true});
    try {
      const v=f.api.view(),type=v.state.schema.marks[mark];
      const attrs=mark==='link'?{href:'https://example.invalid/page'}:undefined;
      v.dispatch(v.state.tr.addMark(1,v.state.doc.content.size-1,type.create(attrs)));
      let marked;v.state.doc.descendants(node=>{if(node.type.name==='image')marked=node;});
      assert.equal(marked.marks[0]?.type.name,mark,'mark must reach the image');
      const saved=flush(f);assert.equal(saved.type,'snapshot',JSON.stringify(saved));
      const reopened=f.api.parse(saved.source);let image;
      reopened.descendants(node=>{if(node.type.name==='image')image=node;});
      assert.deepEqual({...image.attrs},{src:imageSource,alt:'alt',title:'title'});
      assert.equal(image.marks[0]?.type.name,mark,saved.source);
    } finally {f.close();}
  }
});

const longSource = Array.from({ length: 40 }, (_, i) => `Paragraph ${i} of a long note\n`).join("\n");
// Bridge values come from the page's realm; compare their plain data.
const plain = (value) => JSON.parse(JSON.stringify(value));
function reload(f, generation, source, position) {
  f.win.scribbit.load({ generation, source, readOnly: false, ...(position === undefined ? {} : { position }) });
  const index = f.messages.findLastIndex((m) => m.type === "loaded");
  return { index, loaded: f.messages[index] };
}
test("snapshots report the exact ProseMirror selection and the page offset", async () => {
  const f = await setup("First paragraph\n\nSecond paragraph\n");
  try {
    const v = f.api.view(),
      TextSelection = v.state.selection.constructor;
    // A backwards range keeps its direction: anchor after head.
    v.dispatch(v.state.tr.setSelection(TextSelection.create(v.state.doc, 9, 3)));
    f.win.scrollTo(0, 417.5);
    let snapshot = flush(f, "range");
    assert.equal(snapshot.type, "snapshot", JSON.stringify(snapshot));
    assert.deepEqual(plain(snapshot.selection), { type: "text", anchor: 9, head: 3 });
    assert.equal(snapshot.scroll, 417.5);
    // Selection and scrolling are not edits: the clean document is still reused.
    assert.equal("source" in snapshot, false);
    f.win.scribbit.unlock();
    v.dispatch(v.state.tr.setSelection(TextSelection.create(v.state.doc, 20)));
    snapshot = flush(f, "caret");
    assert.deepEqual(plain(snapshot.selection), { type: "text", anchor: 20, head: 20 });
    f.win.scribbit.unlock();
    // Structural selections are reported too, not silently dropped.
    v.dispatch(v.state.tr.setSelection(f.api.NodeSelection.create(v.state.doc, 0)));
    snapshot = flush(f, "node");
    assert.deepEqual(plain(snapshot.selection), { type: "node", anchor: 0 });
    // An inspection-only settlement carries no position.
    f.win.scribbit.unlock();
    const inspection = flush(f, "inspect", true);
    assert.equal("selection" in inspection, false);
    assert.equal("scroll" in inspection, false);
  } finally {
    f.close();
  }
});
test("a captured position is restored inside load, before native hears the document is ready", async () => {
  const f = await setup(longSource);
  try {
    const v = f.api.view(),
      TextSelection = v.state.selection.constructor;
    v.dispatch(v.state.tr.setSelection(TextSelection.create(v.state.doc, 143, 122)));
    f.win.scrollTo(0, 900);
    const closed = flush(f, "close");
    assert.equal(closed.type, "snapshot", JSON.stringify(closed));
    f.win.scribbit.clear("generation-1");
    assert.equal(f.api.view().state.doc.textContent, "");
    // A hidden page runs no frame callbacks: restoration must not need one.
    f.win.requestAnimationFrame = () => 0;
    f.win.scrollPositions.length = 0;
    const { index, loaded } = reload(f, "generation-2", longSource, {
      selection: closed.selection,
      scroll: closed.scroll,
    });
    assert.equal(loaded.accepted, true, JSON.stringify(loaded));
    assert.deepEqual(plain(f.api.view().state.selection.toJSON()), plain(closed.selection));
    assert.deepEqual(f.win.scrollPositions.map((entry) => entry.y), [900]);
    assert.ok(f.win.scrollPositions[0].messages <= index, "scrolled only after reporting loaded");
    assert.equal(f.win.scrollY, 900);
    // Restoring a place is not an edit, and focusing afterwards keeps it.
    f.win.scribbit.focus();
    assert.deepEqual(plain(f.api.view().state.selection.toJSON()), plain(closed.selection));
    assert.equal(f.messages.slice(index).some((m) => m.type === "changed"), false);
    f.win.scribbit.flush("reopened", false, { generation: "generation-2", document: loaded.document });
    const reopened = f.messages.findLast((m) => ["snapshot", "flushError"].includes(m.type));
    assert.equal(reopened.type, "snapshot", JSON.stringify(reopened));
    assert.equal("source" in reopened, false);
    assert.equal(reopened.revision, 0);
    assert.deepEqual(plain(reopened.selection), plain(closed.selection));
    assert.equal(reopened.scroll, 900);
  } finally {
    f.close();
  }
});
test("structural selections return through the same bridge", async () => {
  const f = await setup(`before ![alt](${imageSource}) after\n`, { imagesEnabled: true });
  try {
    const v = f.api.view();
    let image;
    v.state.doc.descendants((node, pos) => {
      if (node.type.name === "image") image = pos;
    });
    v.dispatch(v.state.tr.setSelection(f.api.NodeSelection.create(v.state.doc, image)));
    const closed = flush(f, "close");
    assert.deepEqual(plain(closed.selection), { type: "node", anchor: image });
    f.win.scribbit.clear("generation-1");
    f.win.scribbit.load({
      generation: "generation-2",
      source: `before ![alt](${imageSource}) after\n`,
      readOnly: false,
      imagesEnabled: true,
      position: { selection: closed.selection, scroll: 0 },
    });
    assert.equal(f.messages.findLast((m) => m.type === "loaded").accepted, true);
    assert.equal(f.api.view().state.selection.node?.type.name, "image");
  } finally {
    f.close();
  }
});
test("a position that no longer fits is dropped or clamped and never rejects the document", async () => {
  const f = await setup("One\n\nTwo\n");
  try {
    const end = 9; // inside the second paragraph, after "Two"
    const cases = [
      [{ selection: { type: "text", anchor: 1e9, head: 1e9 }, scroll: 50 }, end, 50],
      [{ selection: { type: "node", anchor: 999999 }, scroll: 12.5 }, end, 12.5],
      [{ selection: { type: "mystery", anchor: 2 }, scroll: 7 }, 2, 7],
      [{ selection: { type: "mystery" }, scroll: 7 }, 1, 7],
      [{ selection: "bad", scroll: "bad" }, 1, 0],
      [{ selection: { type: "text", anchor: -4, head: 2 } }, 1, 0],
      [{ scroll: -5 }, 1, 0],
      [{ scroll: Infinity }, 1, 0],
      [{ scroll: NaN }, 1, 0],
      [{}, 1, 0],
      [null, 1, 0],
    ];
    cases.forEach(([position, head, scroll], number) => {
      f.win.scrollTo(0, 700);
      f.win.scrollPositions.length = 0;
      const { loaded } = reload(f, `generation-${number + 2}`, "One\n\nTwo\n", position);
      const label = JSON.stringify(position);
      assert.equal(loaded.accepted, true, label);
      assert.equal(f.api.view().state.doc.textContent, "OneTwo", label);
      assert.equal(f.api.view().state.selection.head, head, label);
      assert.equal(f.api.view().state.selection.empty, true, label);
      // Exactly one synchronous scroll, to a usable offset.
      assert.deepEqual(f.win.scrollPositions.map((entry) => entry.y), [scroll], label);
    });
  } finally {
    f.close();
  }
});
test("a document loaded without a position starts at the top, never at the previous offset", async () => {
  const f = await setup(longSource);
  try {
    f.win.scrollTo(0, 1200);
    f.win.scrollPositions.length = 0;
    const { loaded } = reload(f, "generation-2", "Another note\n");
    assert.equal(loaded.accepted, true);
    assert.deepEqual(f.win.scrollPositions.map((entry) => entry.y), [0]);
    assert.equal(f.api.view().state.selection.head, 1);
  } finally {
    f.close();
  }
});
test("measured image geometry outlives document replacement so a reopened note keeps its layout", async () => {
  const source = `![alt](${imageSource})\n`,
    options = { imagesEnabled: true, previews: { [imageSource]: imageCapability } };
  const f = await setup(source, options);
  try {
    const first = f.api.view().dom.querySelector(".scribbit-image img");
    assert.equal(first.getAttribute("width"), null);
    Object.defineProperties(first, { complete: { value: true }, naturalWidth: { value: 1600 }, naturalHeight: { value: 800 } });
    first.dispatchEvent(new f.win.Event("load"));
    f.win.scribbit.clear("generation-1");
    assert.equal(f.api.view().dom.querySelector(".scribbit-image img"), null);
    f.win.scribbit.load({ generation: "generation-2", source, readOnly: false, ...options });
    // Before this new element has loaded anything, it already reserves its box.
    const reopened = f.api.view().dom.querySelector(".scribbit-image img");
    assert.notEqual(reopened, first);
    assert.equal(reopened.width, 1600);
    assert.equal(reopened.height, 800);
    // Geometry is presentation only: canonical attrs are untouched.
    assert.deepEqual(plain(imageNodes(f)[0]), { src: imageSource, alt: "alt", title: "" });
  } finally {
    f.close();
  }
});
// Crepe list items capture the view's selection when they mount and dispatch
// it again in a frame callback. A hidden page holds that callback until the
// panel is shown, so it must find nothing left to change.
function holdFrames(f) {
  const held = [],
    run = () => {
      let ran = 0;
      while (held.length) {
        held.shift()(0);
        ran += 1;
      }
      return ran;
    };
  // Each request records the selection the view held when it was made. The
  // list items make theirs while mounting, so this is what they captured.
  run.seen = [];
  f.win.requestAnimationFrame = (callback) => {
    // Requests made before the document arrives still see the cleared page.
    const state = f.api.view().state;
    if (state.doc.content.size > 2) run.seen.push(plain(state.selection.toJSON()));
    return held.push(callback);
  };
  return run;
}
// The first load's own list-item frame must run before frames are held, or
// later mounts would join it instead of scheduling a new one.
const drainFrames = (f) => new Promise((resolve) => f.win.requestAnimationFrame(resolve));
const listSource =
  "# Lists\n\n" +
  Array.from({ length: 40 }, (_, i) => `- Item ${i + 1} of the list`).join("\n") +
  "\n\n- [ ] open task\n- [x] done task\n\nA closing paragraph.\n";
test("frames held while hidden keep a caret restored inside a list", async () => {
  const f = await setup(listSource);
  try {
    await drainFrames(f);
    const v = f.api.view(),
      TextSelection = v.state.selection.constructor;
    let at = -1;
    v.state.doc.descendants((node, pos) => {
      if (node.isText && node.text === "Item 30 of the list") at = pos + 4;
    });
    assert.ok(at > 0);
    for (const [anchor, head] of [[at, at], [at + 9, at]]) {
      const live = f.api.view();
      live.dispatch(live.state.tr.setSelection(TextSelection.create(live.state.doc, anchor, head)));
      const closed = flush(f, `close-${anchor}`);
      assert.equal(closed.type, "snapshot", JSON.stringify(closed));
      f.win.scribbit.clear("generation-list");
      const run = holdFrames(f);
      const { index, loaded } = reload(f, `generation-list-${anchor}`, listSource, {
        selection: closed.selection,
        scroll: 0,
      });
      assert.equal(loaded.accepted, true, JSON.stringify(loaded));
      assert.deepEqual(plain(f.api.view().state.selection.toJSON()), plain(closed.selection));
      assert.ok(run.seen.length > 0, "the list items scheduled their frame");
      for (const seen of run.seen) assert.deepEqual(seen, plain(closed.selection), "mounted under the restored selection");
      assert.ok(run() > 0);
      assert.deepEqual(plain(f.api.view().state.selection.toJSON()), plain(closed.selection));
      f.win.scribbit.focus();
      assert.deepEqual(plain(f.api.view().state.selection.toJSON()), plain(closed.selection));
      assert.equal(f.messages.slice(index).some((m) => m.type === "changed"), false);
    }
  } finally {
    f.close();
  }
});
test("frames held while hidden keep a caret in the closing typing area and a whole-document selection", async () => {
  const source = "- one\n- two\n";
  const f = await setup(source);
  try {
    await drainFrames(f);
    const v = f.api.view(),
      Selection = Object.getPrototypeOf(v.state.selection.constructor);
    const end = Selection.atEnd(v.state.doc);
    v.dispatch(v.state.tr.setSelection(end));
    const closed = flush(f, "close-end");
    assert.equal(v.state.selection.$head.parent.type.name, "paragraph");
    assert.equal(v.state.selection.$head.depth, 1, "caret sits in the appended typing paragraph");
    f.win.scribbit.clear("generation-end");
    let run = holdFrames(f);
    let { loaded } = reload(f, "generation-end-2", source, { selection: closed.selection, scroll: 0 });
    assert.equal(loaded.accepted, true, JSON.stringify(loaded));
    assert.deepEqual(plain(f.api.view().state.selection.toJSON()), plain(closed.selection));
    assert.ok(run.seen.length > 0);
    for (const seen of run.seen) assert.deepEqual(seen, plain(closed.selection), "mounted under the restored selection");
    assert.ok(run() > 0);
    assert.deepEqual(plain(f.api.view().state.selection.toJSON()), plain(closed.selection));

    const all = { type: "all" };
    f.win.scribbit.clear("generation-end-2");
    run = holdFrames(f);
    ({ loaded } = reload(f, "generation-all", source, { selection: all, scroll: 0 }));
    assert.equal(loaded.accepted, true, JSON.stringify(loaded));
    assert.deepEqual(plain(f.api.view().state.selection.toJSON()), all);
    assert.ok(run.seen.length > 0);
    for (const seen of run.seen) assert.deepEqual(seen, all, "mounted under the restored selection");
    assert.ok(run() > 0);
    assert.deepEqual(plain(f.api.view().state.selection.toJSON()), all);

    f.win.scribbit.clear("generation-all");
    run = holdFrames(f);
    ({ loaded } = reload(f, "generation-all-2", source, { selection: all, scroll: 0 }));
    const live = f.api.view();
    // Once the user has edited, the remembered selection is never put back.
    live.dispatch(live.state.tr.insertText("typed", 3));
    run();
    assert.notEqual(f.api.view().state.selection.toJSON().type, "all");
    assert.ok(f.api.view().state.doc.textContent.startsWith("typed"));
  } finally {
    f.close();
  }
});
