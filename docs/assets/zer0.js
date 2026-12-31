// Runs zer0 demos in the page: `<div class="stage" data-demo="counter">`.
//
// docs/web/host.zig is the other half. This file gives it a WebGL2 context, the
// few C library calls it makes, a clock and the page's input. A demo starts when
// it comes near the screen and sleeps while it is out of sight or has nothing
// to draw.

const base = new URL(".", import.meta.url);
let modulePromise;
const loadModule = () => (modulePromise ??= WebAssembly.compileStreaming(fetch(new URL("zer0.wasm", base))));

const text = new TextDecoder();
const bytes = new TextEncoder();

// ---- WebGL2, under the names OpenGL ES uses -------------------------------

function glImports(gl, mem) {
  // OpenGL names things by number and WebGL by object.
  const tables = {};
  const table = (kind) => (tables[kind] ??= [null]);
  const add = (kind, object) => { object.zer0 = table(kind).push(object) - 1; return object.zer0; };
  const get = (kind, id) => table(kind)[id] ?? null;
  const uniforms = [];
  const u8 = () => new Uint8Array(mem().buffer), i32 = () => new Int32Array(mem().buffer);
  const u32 = () => new Uint32Array(mem().buffer), f32 = () => new Float32Array(mem().buffer);
  const str = (p, n) => { const m = u8(); return text.decode(m.subarray(p, n < 0 || n === undefined ? m.indexOf(0, p) : p + n)); };
  const gen = (kind, make) => (n, out) => { for (let i = 0; i < n; i++) u32()[(out >> 2) + i] = add(kind, make()); };
  const del = (kind, drop) => (n, ids) => {
    for (let i = 0; i < n; i++) {
      const id = u32()[(ids >> 2) + i];
      if (get(kind, id)) { drop(get(kind, id)); table(kind)[id] = null; }
    }
  };
  const data = (p, size) => u8().subarray(p, p + size);
  let unpack = 0; // the buffer pixels are read from, when it is not memory
  const pixels = (type, p) => {
    if (unpack) return p; // an offset into that buffer
    if (!p) return null;
    const b = mem().buffer;
    if (type === gl.FLOAT) return new Float32Array(b, p);
    if (type === gl.HALF_FLOAT || type === gl.UNSIGNED_SHORT || type === gl.UNSIGNED_SHORT_5_6_5) return new Uint16Array(b, p);
    if (type === gl.UNSIGNED_INT || type === gl.UNSIGNED_INT_2_10_10_10_REV) return new Uint32Array(b, p);
    return type === gl.BYTE ? new Int8Array(b, p) : new Uint8Array(b, p);
  };
  const setUniform = (call, size, view) => (at, n, p) => { if (at >= 0) gl[call](uniforms[at], view().subarray(p >> 2, (p >> 2) + n * size)); };
  const log = (what, kind) => (id, max, length, out) => {
    const b = bytes.encode(gl[what](get(kind, id)) ?? "").subarray(0, Math.max(0, max - 1));
    if (out) { u8().set(b, out); u8()[out + b.length] = 0; }
    if (length) i32()[length >> 2] = b.length;
  };
  const extensions = (gl.getSupportedExtensions() ?? []).map((e) => { gl.getExtension(e); return "GL_" + e; });
  const extensionText = [];
  let alloc;
  const own = {
    getIntegerv(name, out) {
      const special = { 0x821b: 3, 0x821c: 0, 0x821d: extensions.length }[name];
      let v = special ?? gl.getParameter(name);
      if (v !== null && typeof v === "object") v = v.zer0 ?? v[0] ?? 0;
      i32()[out >> 2] = Number(v ?? 0);
    },
    getStringi(_, i) {
      return (extensionText[i] ??= (() => {
        const b = bytes.encode(extensions[i] + "\0"), p = alloc(b.length);
        u8().set(b, p);
        return p;
      })());
    },
    genVertexArrays: gen("vao", () => gl.createVertexArray()), deleteVertexArrays: del("vao", (o) => gl.deleteVertexArray(o)),
    genFramebuffers: gen("fbo", () => gl.createFramebuffer()), deleteFramebuffers: del("fbo", (o) => gl.deleteFramebuffer(o)),
    genRenderbuffers: gen("rbo", () => gl.createRenderbuffer()), deleteRenderbuffers: del("rbo", (o) => gl.deleteRenderbuffer(o)),
    genBuffers: gen("buf", () => gl.createBuffer()), deleteBuffers: del("buf", (o) => gl.deleteBuffer(o)),
    genTextures: gen("tex", () => gl.createTexture()), deleteTextures: del("tex", (o) => gl.deleteTexture(o)),
    genSamplers: gen("smp", () => gl.createSampler()), deleteSamplers: del("smp", (o) => gl.deleteSampler(o)),
    bindVertexArray: (id) => gl.bindVertexArray(get("vao", id)),
    bindFramebuffer: (t, id) => gl.bindFramebuffer(t, get("fbo", id)),
    bindRenderbuffer: (t, id) => gl.bindRenderbuffer(t, get("rbo", id)),
    bindBuffer(t, id) { if (t === gl.PIXEL_UNPACK_BUFFER) unpack = id; gl.bindBuffer(t, get("buf", id)); },
    bindTexture: (t, id) => gl.bindTexture(t, get("tex", id)),
    bindSampler: (unit, id) => gl.bindSampler(unit, get("smp", id)),
    framebufferTexture2D: (t, a, tt, id, level) => gl.framebufferTexture2D(t, a, tt, get("tex", id), level),
    framebufferTextureLayer: (t, a, id, level, layer) => gl.framebufferTextureLayer(t, a, get("tex", id), level, layer),
    framebufferRenderbuffer: (t, a, rt, id) => gl.framebufferRenderbuffer(t, a, rt, get("rbo", id)),
    drawBuffers: (n, p) => gl.drawBuffers([...u32().subarray(p >> 2, (p >> 2) + n)]),
    invalidateFramebuffer: (t, n, p) => gl.invalidateFramebuffer(t, [...u32().subarray(p >> 2, (p >> 2) + n)]),
    clearBufferfv: (b, i, p) => gl.clearBufferfv(b, i, f32().slice(p >> 2, (p >> 2) + 4)),
    clearBufferiv: (b, i, p) => gl.clearBufferiv(b, i, i32().slice(p >> 2, (p >> 2) + 4)),
    clearBufferuiv: (b, i, p) => gl.clearBufferuiv(b, i, u32().slice(p >> 2, (p >> 2) + 4)),
    bufferData: (t, size, p, usage) => (p ? gl.bufferData(t, data(p, size), usage) : gl.bufferData(t, size, usage)),
    bufferSubData: (t, at, size, p) => gl.bufferSubData(t, at, data(p, size)),
    texImage2D: (t, l, inner, w, h, b, f, type, p) => gl.texImage2D(t, l, inner, w, h, b, f, type, pixels(type, p)),
    texImage3D: (t, l, inner, w, h, d, b, f, type, p) => gl.texImage3D(t, l, inner, w, h, d, b, f, type, pixels(type, p)),
    texSubImage2D: (t, l, x, y, w, h, f, type, p) => gl.texSubImage2D(t, l, x, y, w, h, f, type, pixels(type, p)),
    texSubImage3D: (t, l, x, y, z, w, h, d, f, type, p) => gl.texSubImage3D(t, l, x, y, z, w, h, d, f, type, pixels(type, p)),
    samplerParameteri: (id, name, v) => gl.samplerParameteri(get("smp", id), name, v),
    samplerParameterf: (id, name, v) => gl.samplerParameterf(get("smp", id), name, v),
    createShader: (type) => add("shader", gl.createShader(type)),
    deleteShader: (id) => gl.deleteShader(get("shader", id)),
    shaderSource(id, n, strings, lengths) {
      let source = "";
      for (let i = 0; i < n; i++) source += str(u32()[(strings >> 2) + i], lengths ? i32()[(lengths >> 2) + i] : -1);
      gl.shaderSource(get("shader", id), source);
    },
    compileShader: (id) => gl.compileShader(get("shader", id)),
    getShaderiv: (id, name, out) => { i32()[out >> 2] = name === 0x8b84 ? 1024 : Number(gl.getShaderParameter(get("shader", id), name)); },
    getShaderInfoLog: log("getShaderInfoLog", "shader"),
    createProgram: () => add("program", gl.createProgram()),
    deleteProgram: (id) => gl.deleteProgram(get("program", id)),
    attachShader: (p, s) => gl.attachShader(get("program", p), get("shader", s)),
    linkProgram: (id) => gl.linkProgram(get("program", id)),
    useProgram: (id) => gl.useProgram(get("program", id)),
    getProgramiv: (id, name, out) => { i32()[out >> 2] = name === 0x8b84 ? 1024 : Number(gl.getProgramParameter(get("program", id), name)); },
    getProgramInfoLog: log("getProgramInfoLog", "program"),
    getUniformLocation(id, name) { const at = gl.getUniformLocation(get("program", id), str(name)); return at ? uniforms.push(at) - 1 : -1; },
    getAttribLocation: (id, name) => gl.getAttribLocation(get("program", id), str(name)),
    uniform1i: (at, v) => at >= 0 && gl.uniform1i(uniforms[at], v),
    uniform1fv: setUniform("uniform1fv", 1, f32), uniform2fv: setUniform("uniform2fv", 2, f32),
    uniform3fv: setUniform("uniform3fv", 3, f32), uniform4fv: setUniform("uniform4fv", 4, f32),
    uniform1iv: setUniform("uniform1iv", 1, i32), uniform2iv: setUniform("uniform2iv", 2, i32),
    uniform3iv: setUniform("uniform3iv", 3, i32), uniform4iv: setUniform("uniform4iv", 4, i32),
    uniformMatrix4fv: (at, n, t, p) => at >= 0 && gl.uniformMatrix4fv(uniforms[at], !!t, f32().subarray(p >> 2, (p >> 2) + n * 16)),
    colorMask: (r, g, b, a) => gl.colorMask(!!r, !!g, !!b, !!a),
    vertexAttribPointer: (i, n, type, norm, stride, at) => gl.vertexAttribPointer(i, n, type, !!norm, stride, at),
  };
  const make = (symbol) => {
    const name = symbol[2].toLowerCase() + symbol.slice(3);
    if (own[name]) return own[name];
    if (typeof gl[name] === "function") return (...args) => { const r = gl[name](...args); return typeof r === "boolean" ? +r : r ?? 0; };
    return () => 0;
  };
  return { make, setAlloc: (f) => (alloc = f) };
}

// ---- the C library's calls ------------------------------------------------

function wasiImports(mem) {
  const view = () => new DataView(mem().buffer);
  let line = "";
  const own = {
    fd_write(fd, vecs, n, written) {
      const v = view();
      let total = 0;
      for (let i = 0; i < n; i++) {
        const p = v.getUint32(vecs + i * 8, true), len = v.getUint32(vecs + i * 8 + 4, true);
        line += text.decode(new Uint8Array(mem().buffer, p, len));
        total += len;
      }
      const lines = line.split("\n");
      line = lines.pop();
      for (const l of lines) console.warn(l);
      v.setUint32(written, total, true);
      return 0;
    },
    clock_time_get(_, __, out) { view().setBigUint64(out, BigInt(Math.round(performance.now() * 1e6)), true); return 0; },
    random_get(p, n) { crypto.getRandomValues(new Uint8Array(mem().buffer, p, n)); return 0; },
    environ_sizes_get(count, size) { view().setUint32(count, 0, true); view().setUint32(size, 0, true); return 0; },
    args_sizes_get(count, size) { view().setUint32(count, 0, true); view().setUint32(size, 0, true); return 0; },
    environ_get: () => 0, args_get: () => 0,
    fd_prestat_get: () => 8,
    proc_exit(code) { throw new Error(`zer0 stopped (${code})`); },
  };
  return (name) => own[name] ?? (() => 52); // "not supported"
}

// ---- one running demo -----------------------------------------------------

// zer0.ui.props.CursorShape, in order.
const cursors = "default pointer text grab grabbing ew-resize ns-resize not-allowed crosshair vertical-text move wait progress help context-menu cell copy alias no-drop zoom-in zoom-out all-scroll nesw-resize nwse-resize col-resize row-resize n-resize s-resize e-resize w-resize".split(" ");

const keyNames = {
  Space: "space", Enter: "enter", NumpadEnter: "enter", Backspace: "backspace", Delete: "delete", Insert: "insert", Escape: "escape", Tab: "tab",
  Home: "home", End: "end", PageUp: "page_up", PageDown: "page_down", ContextMenu: "menu",
  ArrowUp: "arrow_up", ArrowDown: "arrow_down", ArrowLeft: "arrow_left", ArrowRight: "arrow_right",
  Minus: "minus", Equal: "equals", BracketLeft: "left_bracket", BracketRight: "right_bracket", Backslash: "backslash",
  Semicolon: "semicolon", Quote: "apostrophe", Backquote: "grave", Comma: "comma", Period: "period", Slash: "slash",
};
const keyName = (e) => {
  if (/^[a-z]$/i.test(e.key)) return "key_" + e.key.toLowerCase(); // the letter typed, whatever the layout
  if (/^Digit\d$/.test(e.code)) return "digit_" + e.code[5];
  if (/^F\d+$/.test(e.code)) return e.code.toLowerCase();
  return keyNames[e.code];
};
const mods = (e) => e.shiftKey | (e.ctrlKey << 1) | (e.altKey << 2) | (e.metaKey << 3) | ((e.repeat ? 1 : 0) << 4);
const isDark = () => document.documentElement.dataset.theme !== "light";

class Demo {
  constructor(stage) {
    this.stage = stage;
    this.name = stage.dataset.demo;
    this.visible = false;
    this.clicks = { at: 0, x: 0, y: 0, n: 0 };
  }

  async start() {
    const module = await loadModule();
    const canvas = (this.canvas = document.createElement("canvas"));
    canvas.tabIndex = 0;
    canvas.setAttribute("role", "application");
    canvas.setAttribute("aria-label", `Live demo: ${this.name.replaceAll("_", " ")}. Press Escape, then Tab, to leave it.`);
    this.stage.prepend(canvas);
    const gl = canvas.getContext("webgl2", { alpha: true, antialias: false, depth: false, stencil: false, premultipliedAlpha: true });
    if (!gl) throw new Error("this browser has no WebGL2");
    const mem = () => this.x.memory;
    const glue = glImports(gl, mem), wasi = wasiImports(mem);
    const page = {
      copy: (p, n) => navigator.clipboard?.writeText(this.read(p, n)).catch(() => {}),
      paste: () => navigator.clipboard?.readText().then((t) => this.send("zer0_paste", t)).catch(() => {}),
    };
    const imports = {};
    for (const { module: from, name } of WebAssembly.Module.imports(module)) {
      (imports[from] ??= {})[name] = from === "gl" ? glue.make(name) : from === "page" ? page[name] : wasi(name);
    }
    this.x = (await WebAssembly.instantiate(module, imports)).exports;
    glue.setAlloc((n) => this.x.zer0_alloc(n));
    this.x._initialize?.();
    this.measure();
    const name = bytes.encode(this.name), p = this.x.zer0_alloc(name.length);
    new Uint8Array(this.x.memory.buffer).set(name, p);
    this.born = performance.now();
    if (!this.x.zer0_start(p, name.length, this.w, this.h, canvas.width, canvas.height, isDark(), matchMedia("(prefers-reduced-motion: reduce)").matches)) throw new Error("the demo did not start");
    this.x.zer0_free(p, name.length);
    canvas.addEventListener("webglcontextlost", () => this.fail(new Error("the graphics context was lost")));
    this.listen();
    this.running = true;
    this.wake();
    this.stage.classList.add("live");
  }

  read(p, n) { return text.decode(new Uint8Array(this.x.memory.buffer, p, n)); }
  /** Call `fn` with a string and wake the demo. */
  send(fn, s, ...rest) {
    const b = bytes.encode(s);
    if (!b.length || !this.running) return;
    const p = this.x.zer0_alloc(b.length);
    new Uint8Array(this.x.memory.buffer).set(b, p);
    this.call(fn, p, b.length, ...rest);
    this.x.zer0_free(p, b.length);
  }
  call(fn, ...args) {
    if (!this.running) return;
    try { this.x[fn](...args); } catch (e) { return this.fail(e); }
    this.wake();
  }
  fail(error) {
    this.running = false;
    console.error(error);
    this.stage.classList.remove("live");
    this.stage.classList.add("failed");
    this.stage.dataset.reason = error.message;
  }

  measure() {
    const r = this.stage.getBoundingClientRect(), s = window.devicePixelRatio || 1;
    this.w = Math.max(1, r.width); this.h = Math.max(1, r.height);
    this.canvas.width = Math.max(1, Math.round(this.w * s));
    this.canvas.height = Math.max(1, Math.round(this.h * s));
  }

  /** Draw soon. */
  wake() {
    if (!this.running || this.raf || !this.visible) return;
    clearTimeout(this.timer);
    this.raf = requestAnimationFrame(() => {
      this.raf = 0;
      let next;
      try { next = this.x.zer0_frame(performance.now() - this.born); } catch (e) { return this.fail(e); }
      this.canvas.style.cursor = cursors[this.x.zer0_cursor()] ?? "default";
      if (next === -2) this.fail(new Error("the demo stopped"));
      else if (next === 0) this.wake();
      else if (next > 0 && next <= 17) this.wake(); // the next frame is soon enough
      else if (next > 0) this.timer = setTimeout(() => this.wake(), next);
    });
  }

  listen() {
    const c = this.canvas;
    const at = (e) => { const r = c.getBoundingClientRect(); return [e.clientX - r.left, e.clientY - r.top]; };
    const pointer = (kind, e, clicks = 1) => this.call("zer0_pointer", kind, ...at(e), Math.max(0, e.button), clicks, 0, 0, mods(e), e.pointerType === "touch");
    c.addEventListener("pointermove", (e) => pointer(0, e));
    c.addEventListener("pointerdown", (e) => {
      const k = this.clicks, near = Math.hypot(e.clientX - k.x, e.clientY - k.y) < 5;
      k.n = near && e.timeStamp - k.at < 400 ? k.n + 1 : 1;
      Object.assign(k, { at: e.timeStamp, x: e.clientX, y: e.clientY });
      c.focus({ preventScroll: true, focusVisible: false });
      c.setPointerCapture(e.pointerId);
      pointer(1, e, k.n);
      e.preventDefault();
    });
    c.addEventListener("pointerup", (e) => {
      pointer(2, e, this.clicks.n);
      if (e.pointerType === "touch") { this.call("zer0_leave"); if (this.x.zer0_typing()) this.keyboard(); }
    });
    c.addEventListener("pointercancel", (e) => pointer(4, e));
    c.addEventListener("pointerleave", () => this.call("zer0_leave"));
    c.addEventListener("contextmenu", (e) => e.preventDefault());
    // The page keeps the wheel until the demo has been clicked.
    c.addEventListener("wheel", (e) => {
      if (document.activeElement !== c) return;
      e.preventDefault();
      const unit = e.deltaMode === 1 ? 1 / 3 : 1 / 40;
      this.call("zer0_pointer", 3, ...at(e), 0, 0, e.deltaX * unit, e.deltaY * unit, mods(e), false);
    }, { passive: false });
    const key = (down) => (e) => {
      // Escape, then Tab, leaves the demo, so that it never traps the focus.
      if (e.code === "Tab" && this.leaving) return;
      if (down) this.leaving = e.code === "Escape";
      const name = keyName(e);
      if (name) this.send("zer0_key", name, down, mods(e));
      if (down && !e.ctrlKey && !e.metaKey && [...e.key].length === 1) this.call("zer0_char", e.key.codePointAt(0));
      if (name && !(e.ctrlKey && /key_[rtwnl]/.test(name)) && !/^f\d/.test(name)) e.preventDefault();
    };
    c.addEventListener("keydown", key(true));
    c.addEventListener("keyup", key(false));
    c.addEventListener("focus", () => { this.leaving = false; this.call("zer0_focus", true); });
    c.addEventListener("blur", () => this.call("zer0_focus", false));
    document.addEventListener("themechange", () => this.call("zer0_dark", isDark()));
    new ResizeObserver(() => {
      const was = [this.w, this.h, this.canvas.width];
      this.measure();
      if (was[0] !== this.w || was[1] !== this.h || was[2] !== this.canvas.width) this.call("zer0_resize", this.w, this.h, c.width, c.height);
    }).observe(this.stage);
  }

  /** Phones show their keyboard for a real field only. */
  keyboard() {
    if (!this.field) {
      this.field = Object.assign(document.createElement("input"), { className: "stage-field", autocapitalize: "off" });
      this.field.addEventListener("beforeinput", (e) => {
        e.preventDefault();
        if (e.inputType === "deleteContentBackward") { this.send("zer0_key", "backspace", true, 0); this.send("zer0_key", "backspace", false, 0); }
        for (const ch of e.data ?? "") this.call("zer0_char", ch.codePointAt(0));
      });
      this.stage.append(this.field);
    }
    this.field.focus({ preventScroll: true });
    this.call("zer0_focus", true);
  }
}

const seen = new IntersectionObserver((entries) => {
  for (const { target, isIntersecting } of entries) {
    const demo = (target.zer0 ??= new Demo(target));
    demo.visible = isIntersecting;
    if (isIntersecting && !demo.started) { demo.started = true; demo.start().catch((e) => demo.fail(e)); } else demo.wake();
  }
}, { rootMargin: "200px" });
for (const stage of document.querySelectorAll("[data-demo]")) seen.observe(stage);
