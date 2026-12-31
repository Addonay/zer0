// The moving background: squares on a grid, each on or off by an ordered
// dither of a slow field. A zero turns in it, and it gives way to the pointer.
const still = matchMedia("(prefers-reduced-motion: reduce)");
const vertex = "attribute vec2 p; void main() { gl_Position = vec4(p, 0., 1.); }";
const fragment = `precision highp float;
uniform vec2 size, mouse, centre; uniform float cell, time, push, wake, radius; uniform vec3 ink; uniform float strength;
float bayer2(vec2 a) { a = floor(a); return fract(a.x / 2. + a.y * a.y * .75); }
float bayer(vec2 a) { return bayer2(a / 4.) / 16. + bayer2(a / 2.) / 4. + bayer2(a); }
float hash(vec2 p) { return fract(sin(dot(p, vec2(41.3, 289.1))) * 43758.5); }
float noise(vec2 p) {
  vec2 i = floor(p), f = fract(p); f = f * f * (3. - 2. * f);
  return mix(mix(hash(i), hash(i + vec2(1, 0)), f.x), mix(hash(i + vec2(0, 1)), hash(i + 1.), f.x), f.y);
}
void main() {
  vec2 at = vec2(gl_FragCoord.x, size.y - gl_FragCoord.y), c = floor(at / cell), p = (c + .5) * cell;
  vec2 away = p - mouse; float near = exp(-dot(away, away) / (radius * radius * .12)) * push;
  vec2 q = p / radius + normalize(away + .001) * near * .25;
  float flow = noise(q * 2.2 + vec2(time * .07, -time * .05) + noise(q * 3. - time * .06) * 1.3);
  // The zero: a tube bent into an oval, seen as it turns.
  vec2 z = (p - centre) / radius; float turn = time * .3, squash = mix(.5, 1., abs(cos(turn)));
  z = mat2(.96, .28, -.28, .96) * z; z.x /= squash; z += near * .3;
  float ring = abs(length(z * vec2(1.35, 1.)) - .74), tube = smoothstep(.27, .0, ring);
  float light = .62 + .38 * sin(atan(z.y, z.x) * 1. + time * .5);
  float v = smoothstep(.22, .9, flow) * .5 + tube * light * .8 + near * .35;
  float edge = length((p - centre) / size.xy);
  v *= smoothstep(wake * 1.6, wake * 1.6 - .35, edge);
  float on = step(bayer(c) + .02, v), gap = step(max(fract(at.x / cell), fract(at.y / cell)), .7);
  gl_FragColor = vec4(ink, 1.) * on * gap * strength * (.55 + .45 * v);
}`;

function start(canvas) {
  const gl = canvas.getContext("webgl", { alpha: true, antialias: false, powerPreference: "low-power" });
  if (!gl) return;
  const program = gl.createProgram();
  for (const [kind, text] of [[gl.VERTEX_SHADER, vertex], [gl.FRAGMENT_SHADER, fragment]]) {
    const shader = gl.createShader(kind);
    gl.shaderSource(shader, text);
    gl.compileShader(shader);
    if (!gl.getShaderParameter(shader, gl.COMPILE_STATUS)) return console.error(gl.getShaderInfoLog(shader));
    gl.attachShader(program, shader);
  }
  gl.linkProgram(program);
  gl.useProgram(program);
  gl.bindBuffer(gl.ARRAY_BUFFER, gl.createBuffer());
  gl.bufferData(gl.ARRAY_BUFFER, new Float32Array([-1, -1, 3, -1, -1, 3]), gl.STATIC_DRAW);
  gl.enableVertexAttribArray(0);
  gl.bindAttribLocation(program, 0, "p");
  gl.vertexAttribPointer(gl.getAttribLocation(program, "p"), 2, gl.FLOAT, false, 0, 0);
  const set = (name, ...v) => gl[`uniform${v.length}f`](gl.getUniformLocation(program, name), ...v);

  let seen = false, queued = 0, last = 0, first = 0, scale = 1;
  const mouse = { x: 0, y: 0, tx: 0, ty: 0, push: 0, to: 0 };
  const size = () => {
    scale = Math.min(devicePixelRatio, 2);
    canvas.width = canvas.clientWidth * scale;
    canvas.height = canvas.clientHeight * scale;
    gl.viewport(0, 0, canvas.width, canvas.height);
    ask();
  };
  const ask = () => { if (seen && !queued) queued = requestAnimationFrame(draw); };
  function draw(now) {
    queued = 0;
    if (!still.matches && now - last < 30) return ask();
    last = now;
    first ||= now;
    mouse.x += (mouse.tx - mouse.x) * .14; mouse.y += (mouse.ty - mouse.y) * .14; mouse.push += (mouse.to - mouse.push) * .08;
    const light = document.documentElement.dataset.theme === "light", w = canvas.width, h = canvas.height;
    set("size", w, h); set("cell", 3 * scale); set("radius", Math.min(w * .5, 330 * scale)); set("centre", w / 2, Math.min(h * .5, 232 * scale));
    set("mouse", mouse.x * scale, mouse.y * scale); set("push", mouse.push);
    set("time", still.matches ? 3 : now / 1000 + 2); set("wake", still.matches ? 1 : Math.min(1, (now - first) / 1500));
    set("ink", ...(light ? [0, 0, 0] : [1, 1, 1])); set("strength", light ? .11 : .15);
    gl.clearColor(0, 0, 0, 0); gl.clear(gl.COLOR_BUFFER_BIT);
    gl.drawArrays(gl.TRIANGLES, 0, 3);
    if (!still.matches) ask();
  }
  gl.enable(gl.BLEND); gl.blendFunc(gl.ONE, gl.ONE_MINUS_SRC_ALPHA);
  new ResizeObserver(size).observe(canvas);
  new IntersectionObserver(([e]) => { seen = e.isIntersecting; ask(); }).observe(canvas);
  document.addEventListener("themechange", ask);
  const area = canvas.parentElement;
  area.addEventListener("pointermove", (e) => {
    const box = canvas.getBoundingClientRect();
    mouse.tx = e.clientX - box.left; mouse.ty = e.clientY - box.top;
    if (mouse.push < .02) { mouse.x = mouse.tx; mouse.y = mouse.ty; }
    mouse.to = 1;
  }, { passive: true });
  area.addEventListener("pointerleave", () => { mouse.to = 0; });
}
document.querySelectorAll("canvas.field").forEach(start);
