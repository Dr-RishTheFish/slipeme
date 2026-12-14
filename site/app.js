const $ = (selector) => document.querySelector(selector);
const dialog = $("dialog");
const video = $("dialog video");
$("#watch").onclick = () => {
  stopCamera();
  dialog.showModal();
  video.play().catch(() => {}); // Native controls remain available.
};
$("dialog button").onclick = () => dialog.close();
dialog.onclick = (event) => {
  if (event.target === dialog) dialog.close();
};
dialog.onclose = () => video.pause();

document.querySelectorAll("[data-image]").forEach((step) => {
  step.ontoggle = () => {
    if (!step.open) return;
    $("#preview").src = "assets/" + step.dataset.image + ".webp";
    $("#preview").alt = step
      .querySelector("summary")
      .textContent.trim()
      .slice(2)
      .trim();
  };
});

const files = [
  ["Moraine Lake.jpg", "4.8 MB", "JPEG image", "lake"],
  ["Slipeme Setup.dmg", "840 MB", "Disk image", "icon"],
  ["Meadow.png", "8.2 MB", "PNG image", "meadow"],
  ["Screenshot 01.png", "2.3 MB", "PNG image", "deck"],
  ["Moraine Lake (1).jpg", "4.8 MB", "JPEG image", "lake"],
];
const stack = $(".stack");
const choices = [];
let drag,
  busy = false;
const motion = matchMedia("(prefers-reduced-motion: reduce)");
function render() {
  const i = choices.length;
  const complete = i === files.length;
  $("#undo").disabled = !i;
  $("#trash").disabled = $("#keep").disabled = complete;
  $(".hint").hidden = i > 0;
  if (complete) {
    if (session?.hero) stopCamera();
    const kept = choices.filter((x) => x > 0).length;
    stack.innerHTML = `<div class="card end"><h3>All sorted!</h3><p>${kept} kept · ${i - kept} queued for Trash<br>Sample files only</p><button class="pill dark">Try again</button></div>`;
    $(".end button").onclick = () => {
      choices.length = 0;
      render();
      $("#keep").focus();
    };
    return;
  }
  const [name, size, type, art] = files[i];
  stack.innerHTML =
    '<div class="card back"></div>'.repeat(Math.min(2, files.length - i - 1)) +
    `
    <div class="card front">
      <img class="art" draggable="false" alt="" src="assets/${art}.${art === "icon" ? "png" : "webp"}">
      <div class="meta">
        <svg viewBox="0 0 24 24"><rect x="3" y="3" width="18" height="18" rx="3"/><circle cx="9" cy="9" r="2"/><path d="m6 21 10-10 5 5"/></svg>
        <div>${name}<small>${size} · ${type}</small></div><span>${i + 1} / ${files.length}</span>
      </div>
      <div class="stamp"></div>
    </div>`;
}
function move(x) {
  const card = $(".front");
  card.style.transform = `translateX(${x}px) rotate(${x / 12}deg)`;
  const label = $(".stamp");
  label.style.opacity = Math.min(Math.abs(x) / 60, 1);
  label.style.color = x > 0 ? "#058357" : "#d83939";
  label.textContent = x > 0 ? "KEEP" : "QUEUE";
}
async function choose(direction) {
  const card = $(".front");
  if (!card || busy || drag) return;
  busy = true;
  move(direction * card.offsetWidth * 1.15);
  await card.animate([{ opacity: 1 }, { opacity: 0 }], motion.matches ? 0 : 240)
    .finished;
  choices.push(direction);
  render();
  busy = false;
}
function undo() {
  if (busy || drag || !choices.length) return;
  const direction = choices.pop();
  render();
  $(".front").animate(
    [
      { transform: `translateX(${direction * 50}%)`, opacity: 0 },
      { transform: "none", opacity: 1 },
    ],
    motion.matches ? 0 : 200,
  );
}
$("#keep").onclick = () => choose(1);
$("#trash").onclick = () => choose(-1);
$("#undo").onclick = undo;
stack.onpointerdown = (event) => {
  if (busy || drag || event.button || !event.target.closest(".front")) return;
  stack.setPointerCapture(event.pointerId);
  drag = { id: event.pointerId, start: event.clientX };
  $(".front").style.transition = "none";
};
stack.onpointermove = (event) => {
  if (event.pointerId === drag?.id) move(event.clientX - drag.start);
};
stack.onpointerup = stack.onlostpointercapture = (event) => {
  if (event.pointerId !== drag?.id) return;
  const x = event.type === "pointerup" ? event.clientX - drag.start : 0;
  drag = null;
  $(".front").style.removeProperty("transition");
  if (Math.abs(x) > stack.offsetWidth * 0.2) choose(Math.sign(x));
  else move(0);
};
document.addEventListener("keydown", (event) => {
  if (
    $("dialog[open]") ||
    event.repeat ||
    event.altKey ||
    event.metaKey ||
    event.ctrlKey
  )
    return;
  const rect = stack.getBoundingClientRect();
  if (rect.bottom < 0 || rect.top > innerHeight) return;
  if (event.key === "ArrowRight") choose(1);
  if (event.key === "ArrowLeft") choose(-1);
});
render();
