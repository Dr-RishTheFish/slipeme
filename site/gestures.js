// Project the film's dotted sphere, eyes, and smile onto the canvas.
const orb = $("#orb"),
  ctx = orb.getContext("2d");
const { sin, cos, PI } = Math;
const dots = [];
for (let j = -16; j <= 16; j++) {
  const lat = (j * PI) / 34,
    count = Math.floor(69 * cos(lat));
  for (let k = 0; k < count; k++)
    dots.push([cos(lat), sin(lat), (k * 2 * PI) / count]);
}
function drawOrb(t, nod, still = false) {
  const accent = nod ? "#ff8572" : "#71f4b4";
  const pulse = (v) => Math.exp(-(((t - v) / 0.14) ** 2));
  const tilt =
    (nod ? 0.46 * (pulse(0.37) + (phoneMode ? 0 : pulse(0.94))) : 0) - 0.05;
  const yaw = still
    ? 0
    : nod
      ? 0.1 * sin(t * 3)
      : -0.68 *
        sin((t - 0.08) * PI * 2) *
        Math.exp(-(((t - 0.61) / 0.53) ** 4));
  ctx.setTransform(0.75, 0, 0, 0.75, 320, 320);
  ctx.clearRect(-430, -430, 860, 860);
  const glow = ctx.createRadialGradient(0, 0, 0, 0, 0, 420);
  glow.addColorStop(0, accent + "44");
  glow.addColorStop(1, accent + "00");
  ctx.fillStyle = glow;
  ctx.fillRect(-430, -430, 860, 860);
  for (let j = 0; j < 3; j++) {
    const radius = 326 + j * 34 + 13 * sin(t * 3 + j),
      start = t * 1.26 + j * 2.04;
    ctx.beginPath();
    ctx.arc(0, 0, radius, 0, 2 * PI);
    ctx.lineWidth = 1.5;
    ctx.strokeStyle = "#ffffff15";
    ctx.stroke();
    ctx.beginPath();
    ctx.arc(0, 0, radius, start, start + 0.73);
    ctx.lineWidth = 5;
    ctx.strokeStyle = accent;
    ctx.stroke();
  }
  function project(x, y, z) {
    const depth = z * cos(yaw) - x * sin(yaw);
    return [
      275 * (x * cos(yaw) + z * sin(yaw)),
      275 * (y * cos(tilt) + depth * sin(tilt)),
      depth * cos(tilt) - y * sin(tilt),
    ];
  }
  ctx.fillStyle = accent;
  for (const [r, h, angle] of dots) {
    const a = angle + t * 0.1;
    const [x, y, z] = project(sin(a) * r, h, cos(a) * r);
    if (z <= 0.01) continue;
    ctx.globalAlpha = 0.13 + 0.65 * (1 - z) ** 0.65;
    ctx.beginPath();
    ctx.arc(x, y, 3, 0, 2 * PI);
    ctx.fill();
  }
  ctx.globalAlpha = 1;
  ctx.lineCap = "round";
  ctx.strokeStyle = "#fff";
  for (const sign of [-1, 0, 1]) {
    ctx.lineWidth = sign ? 34 : 22;
    ctx.beginPath();
    for (let i = 0; i <= 36; i++) {
      const x = sign ? sign * 0.28 : (i / 36 - 0.5) * 0.66;
      const y = sign ? -0.225 + (0.215 * i) / 36 : 0.34 - x * x * 1.1;
      const [u, v] = project(x, y, Math.sqrt(1 - x * x - y * y));
      ctx.lineTo(u, v);
    }
    ctx.stroke();
  }
}
let animation;
function animateFace(nod) {
  cancelAnimationFrame(animation);
  const start = performance.now(),
    duration = nod && phoneMode ? 720 : 1270;
  function frame(now) {
    drawOrb((now - start) / 1000, nod);
    if (now - start < duration) animation = requestAnimationFrame(frame);
    else drawOrb(0, nod, true);
  }
  if (motion.matches) drawOrb(0, nod, true);
  else frame(start);
}
const feedback = $("#feedback"),
  cameraButton = $("#camera"),
  idleMessage = feedback.textContent;
const feed = $("#feed"),
  modes = document.querySelectorAll(".modes button");
const item = $("#item"),
  result = $("#result"),
  mark = $("#mark");
let phoneMode = false,
  playing = false,
  session = null,
  pointer = null;
const decks = [
  { samples: files, history: [] },
  {
    samples: [
      ["IMG_0428.png", "8.2 MB", "", "meadow"],
      ["IMG_0371.jpg", "4.8 MB", "", "lake"],
      ["Screenshot.png", "2.3 MB", "", "deck"],
      ["IMG_0372.jpg", "4.8 MB", "", "lake"],
    ],
    history: [],
  },
];
const deck = () => decks[Number(phoneMode)];
const complete = () => deck().history.length === deck().samples.length;
const hint = "Sample files only · Drag a card or try a gesture";
for (const id of ["trash", "undo", "keep"])
  $("#app-" + id).append($("#" + id + " svg").cloneNode(true));
function controls() {
  modes.forEach((button) => (button.disabled = playing));
  for (const id of ["#nod", "#shake", "#app-keep", "#app-trash"])
    $(id).disabled = playing || complete();
  $("#app-undo").disabled = playing || !deck().history.length;
  $("#restart").disabled = playing;
}
function renderSandbox(message = hint) {
  const { history, samples } = deck();
  const queued = history.filter(Boolean).length,
    kept = history.length - queued;
  $("#machine").className = phoneMode ? "handset" : "mac";
  $("#folder").textContent = phoneMode ? "Photos" : "Downloads";
  $("#position").textContent =
    Math.min(history.length + 1, samples.length) + " / " + samples.length;
  $("#queued").textContent = queued + " queued";
  $("#saved").textContent = kept + " kept";
  $("#totals").textContent = queued + " queued · " + kept + " kept";
  $("#finished").hidden = !complete();
  item.hidden = complete();
  mark.textContent = "";
  item.style.transform = "";
  if (!complete()) {
    const [name, size, , art] = samples[history.length];
    $("#sample").textContent = name;
    $("#size").textContent = size;
    $("#piece").src = "assets/" + art + (art === "icon" ? ".png" : ".webp");
    $("#piece").classList.toggle("icon-art", art === "icon");
  } else if (session && !session.hero) stopCamera();
  result.textContent = message;
  controls();
}
function stamp(nod) {
  mark.classList.toggle("yes", !nod);
  mark.textContent = nod ? "QUEUED" : "KEPT";
}
async function demonstrate(nod, instant = false) {
  if (playing || pointer || complete()) return;
  playing = true;
  controls();
  animateFace(nod);
  const name = $("#sample").textContent;
  const delay =
    motion.matches || instant ? 0 : nod ? (phoneMode ? 390 : 960) : 670;
  result.textContent = nod
    ? phoneMode
      ? "Nodding…"
      : "Nodding twice…"
    : "Shaking…";
  if (delay) await new Promise((resolve) => setTimeout(resolve, delay));
  stamp(nod);
  const message = name + (nod ? " queued for Trash" : " kept");
  result.textContent = message;
  if (!motion.matches) {
    const exit = nod
      ? "translateX(-145%) rotate(-19deg)"
      : "translateX(145%) rotate(19deg)";
    await item.animate(
      [
        { transform: item.style.transform || "none", opacity: 1 },
        { transform: exit, opacity: 0 },
      ],
      { delay: instant ? 150 : 330, duration: 310, easing: "ease-in" },
    ).finished;
  }
  deck().history.push(nod);
  playing = false;
  renderSandbox(message);
  if (!complete() && !motion.matches)
    item.animate(
      [
        { opacity: 0, transform: "scale(.92)" },
        { opacity: 1, transform: "none" },
      ],
      { duration: 220 },
    );
}
$("#nod").onclick = () => demonstrate(true);
$("#shake").onclick = () => demonstrate(false);
$("#app-trash").onclick = () => demonstrate(true, true);
$("#app-keep").onclick = () => demonstrate(false, true);
$("#app-undo").onclick = () => {
  if (pointer) return;
  deck().history.pop();
  renderSandbox("Last choice undone");
};
$("#finished button").onclick = $("#restart").onclick = () => {
  if (pointer) return;
  deck().history.length = 0;
  renderSandbox();
};
item.onpointerdown = (e) => {
  if (playing || pointer || e.button) return;
  pointer = { id: e.pointerId, x: e.clientX };
  item.setPointerCapture(e.pointerId);
};
item.onpointermove = (e) => {
  if (e.pointerId !== pointer?.id) return;
  const dx = e.clientX - pointer.x;
  item.style.transform = "translateX(" + dx + "px) rotate(" + dx / 10 + "deg)";
  if (Math.abs(dx) > item.offsetWidth * 0.2) stamp(dx < 0);
  else mark.textContent = "";
};
item.onpointerup = item.onlostpointercapture = (e) => {
  if (e.pointerId !== pointer?.id) return;
  const dx = e.type === "pointerup" ? e.clientX - pointer.x : 0;
  pointer = null;
  if (Math.abs(dx) > item.offsetWidth * 0.2) demonstrate(dx < 0, true);
  else renderSandbox();
};
modes.forEach((button, index) => {
  button.onclick = () => {
    if (playing || pointer || phoneMode === Boolean(index)) return;
    phoneMode = Boolean(index);
    modes.forEach((mode) =>
      mode.setAttribute("aria-pressed", String(mode === button)),
    );
    $("#nod b").textContent = phoneMode ? "Nod" : "Double nod";
    $("#prompt").firstChild.textContent = phoneMode
      ? "Nod to queue for Trash."
      : "Double nod to queue for Trash.";
    if (session) session.recalibrate = true;
    renderSandbox();
    animateFace(true);
  };
});
drawOrb(0, true, true);
renderSandbox();
const intro = new IntersectionObserver(
  ([entry]) => {
    if (entry.isIntersecting) {
      intro.disconnect();
      if (!playing && !session) animateFace(true);
    }
  },
  { threshold: 0.8 },
);
intro.observe(orb);
$("#self button").onclick = () => stopCamera();

// Normalize nose motion by eye spacing to reduce sensitivity to camera distance.
function gestureReader(aspect = 1, status = feedback, single = phoneMode) {
  let center,
    start,
    dip = false,
    nodAt = 0,
    side = 0,
    turnAt = 0;
  return (points, now) => {
    if (!points) {
      center = null;
      status.textContent = "Camera on · Center your face in the frame.";
      return;
    }
    const left = points[33],
      right = points[263],
      nose = points[1];
    const scale = Math.hypot(right.x - left.x, (right.y - left.y) * aspect);
    const x = (nose.x - (left.x + right.x) / 2) / scale;
    const y = ((nose.y - (left.y + right.y) / 2) * aspect) / scale;
    if (!center) {
      start = now;
      center = { x, y };
      dip = false;
      nodAt = side = 0;
    }
    if (now - start < 800) {
      center.x += (x - center.x) * 0.3;
      center.y += (y - center.y) * 0.3;
      status.textContent = "Camera on · Look straight ahead for a moment.";
      return;
    }
    const dx = x - center.x,
      dy = y - center.y;
    if (now - nodAt > 1450) nodAt = 0;
    if (now - turnAt > 1200) side = 0;
    if (Math.abs(dx) > 0.115) {
      if (side && side !== Math.sign(dx)) return "shake";
      side = Math.sign(dx);
      turnAt = now;
      dip = false;
      nodAt = 0;
    } else if (dy > 0.074) {
      dip = true;
      side = 0;
    } else if (dip && dy < 0.035) {
      dip = false;
      if (single || (nodAt && now - nodAt > 180)) return "nod";
      nodAt = now;
    }
    status.textContent = nodAt
      ? "Camera on · Nod once more to queue."
      : single
        ? "Camera on · Nod or shake your head."
        : "Camera on · Nod twice or shake your head.";
  };
}
const heroNote = $("#live-note");
const initialNote = heroNote.textContent;
const live = $("#live");
function stopCamera(message) {
  const active = session;
  if (!active) return;
  session = null;
  active.observer.disconnect();
  cancelAnimationFrame(active.frame);
  active.stream?.getTracks().forEach((track) => track.stop());
  active.detector?.close();
  feed.srcObject = null;
  $("#self").hidden = true;
  $(".tracking").append($("#self"));
  $("#hero-preview").hidden = true;
  $(".hero").classList.remove("is-live");
  $("#camera span").textContent = "Turn on camera";
  $("#live span").textContent = "Try with camera";
  active.status.textContent =
    message || (active.hero ? initialNote : idleMessage);
}
live.onclick = () => toggleCamera(true);
cameraButton.onclick = () => toggleCamera(false);
function toggleCamera(hero) {
  if (session) {
    const same = session.hero === hero;
    stopCamera();
    if (same) return;
  }
  const consent = $("#consent");
  // Escape leaves returnValue unchanged, so reset it before every session.
  consent.returnValue = "";
  consent.onclose = () => {
    if (consent.returnValue === "agree" && !document.hidden) startCamera(hero);
  };
  consent.showModal();
}
async function startCamera(hero) {
  const status = hero ? heroNote : feedback;
  const active = (session = { hero, status });
  active.observer = new IntersectionObserver(([entry]) => {
    if (!entry.isIntersecting && session === active) stopCamera();
  });
  active.observer.observe(hero ? live : cameraButton);
  $(hero ? "#live span" : "#camera span").textContent = "Stop camera";
  status.textContent = "Allow camera access to try sorting sample files.";
  if (hero) {
    if (choices.length === files.length) {
      choices.length = 0;
      render();
    }
  } else if (complete()) {
    deck().history.length = 0;
    renderSandbox();
  }
  feed.muted = feed.playsInline = true;
  const failed = () =>
    stopCamera(
      hero
        ? "Camera unavailable. Swipe the cards or use the arrow keys."
        : "Camera unavailable. Try the gesture buttons below.",
    );
  try {
    const stream = await navigator.mediaDevices.getUserMedia({
      video: { facingMode: "user", width: 640 },
      audio: false,
    });
    if (session !== active) return stream.getTracks().forEach((t) => t.stop());
    active.stream = feed.srcObject = stream;
    if (hero) {
      $(".hero").classList.add("is-live");
      $("#hero-preview").prepend($("#self"));
      $("#hero-preview").hidden = false;
    }
    $("#self").hidden = false;
    if (matchMedia("(max-width:800px)").matches) {
      const panel = hero ? $("#hero-preview") : $(".sandbox");
      panel.scrollIntoView({ block: hero ? "start" : "center" });
    }
    stream.getVideoTracks()[0].onended = () => {
      if (session === active) failed();
    };
    status.textContent = "Camera on · Loading local gesture detection…";
    await feed.play();
    const { FaceLandmarker } =
      await import("./assets/vision/vision_bundle.mjs");
    if (session !== active) return;
    const detector = await FaceLandmarker.createFromOptions(
      {
        wasmLoaderPath: "assets/vision/vision_wasm_internal.js",
        wasmBinaryPath: "assets/vision/vision_wasm_internal.wasm",
      },
      {
        baseOptions: { modelAssetPath: "assets/vision/face.task" },
        runningMode: "VIDEO",
      },
    );
    if (session !== active) return detector.close();
    active.detector = detector;
    const aspect = feed.videoHeight / feed.videoWidth;
    let read = gestureReader(aspect, status, !hero && phoneMode),
      lastFrame = -100;
    function tick(now) {
      if (active !== session) return;
      try {
        const paused = hero ? busy || drag : playing || pointer;
        if (paused || active.recalibrate) {
          lastFrame = 0;
          active.recalibrate = false;
        }
        if (!paused && now - lastFrame > 50) {
          if (lastFrame === 0)
            read = gestureReader(aspect, status, !hero && phoneMode);
          lastFrame = now;
          const action = read(
            detector.detectForVideo(feed, now).faceLandmarks[0],
            now,
          );
          if (action) {
            status.textContent =
              "Camera on · " +
              (action === "nod"
                ? !hero && phoneMode
                  ? "Nod detected"
                  : "Double nod detected"
                : "Shake detected");
            if (hero) choose(action === "nod" ? -1 : 1);
            else demonstrate(action === "nod", true);
            read = gestureReader(aspect, status, !hero && phoneMode);
          }
        }
        active.frame = requestAnimationFrame(tick);
      } catch {
        failed();
      }
    }
    active.frame = requestAnimationFrame(tick);
  } catch {
    if (active === session) failed();
  }
}
window.addEventListener("pagehide", () => stopCamera());
document.addEventListener("visibilitychange", () => {
  if (document.hidden) stopCamera();
});
document.querySelector("#youtube-demo").addEventListener("click", () => stopCamera());
