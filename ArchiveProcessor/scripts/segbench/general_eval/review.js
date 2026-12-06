"use strict";

const $ = id => document.getElementById(id);
const assignment = window.assignment;
const {runs, phase, packet, filename} = assignment;
const timed = phase === "timed";
const usesTimer = timed;
const labels = {
  new: "New Document",
  same: "Continuation",
  box: "Box Label",
  folder: "Folder Label",
  unsure: "Not Sure / Hard to Read"
};
const pairs = runs.flatMap((run, r) => run.map((_, p) => [r, p]));
const paths = new Set(runs.flat(1).flatMap(item => item.photos));
const storageKey = "archival-photo-review-" + packet;
const blank = () => ({packet, mode: "browser", position: 0, updated: 0, turns: {},
  runs: runs.map(run => ({active_ms: 0, answers: run.map(() => ({choice: null, note: ""}))}))});
let state = blank();
let started = null;
let undo = null;
let earlier = false;
let later = false;
let storageNotice = "";

function validBackup(value) {
  return value && value.packet === packet && value.mode === "browser" &&
    Number.isSafeInteger(value.updated) && value.updated >= 0 &&
    Number.isInteger(value.position) && value.position >= 0 && value.position < pairs.length &&
    value.turns && !Array.isArray(value.turns) && typeof value.turns === "object" &&
    Object.entries(value.turns).every(([path, turn]) => paths.has(path) && [0, 90, 180, 270].includes(turn)) &&
    Array.isArray(value.runs) && value.runs.length === runs.length && value.runs.every((run, r) =>
      run && Number.isSafeInteger(run.active_ms) && run.active_ms >= 0 && Array.isArray(run.answers) &&
      run.answers.length === runs[r].length && run.answers.every(answer => answer &&
        (answer.choice === null || Object.hasOwn(labels, answer.choice)) &&
        typeof answer.note === "string" && answer.note.length <= 2000));
}

function status(message, warning = false) {
  $("save-status").textContent = message;
  $("save-status").classList.toggle("warning", warning);
}

try {
  const stored = localStorage.getItem(storageKey);
  if (stored) {
    const saved = JSON.parse(stored);
    if (validBackup(saved)) state = saved;
    else storageNotice = "Open your latest file with Load Previous Backup.";
  }
} catch {
  storageNotice = "Automatic saving may be unavailable. Use Save Backup File.";
}

const current = () => pairs[state.position];
const currentRun = () => state.runs[current()[0]];
const currentItem = () => runs[current()[0]][current()[1]];
const currentAnswer = () => currentRun().answers[current()[1]];

function tick() {
  if (!usesTimer) return;
  const now = performance.now();
  if (started !== null) {
    currentRun().active_ms += Math.max(0, Math.floor(now - started));
    started = now;
  }
  const seconds = Math.floor(currentRun().active_ms / 1000);
  $("elapsed").value = Math.floor(seconds / 60) + ":" + String(seconds % 60).padStart(2, "0");
}

function save() {
  state.updated = Date.now();
  try {
    localStorage.setItem(storageKey, JSON.stringify(state));
    status("Saved automatically at " + new Date(state.updated).toLocaleTimeString([], {
      hour: "numeric", minute: "2-digit", second: "2-digit"
    }));
  } catch {
    status("Automatic saving is unavailable. Use Save Backup File.", true);
  }
}

function pause() {
  if (!usesTimer || started === null) return;
  tick();
  started = null;
  save();
  controls();
}

function updateZoomReadout(side, zoom) {
  const percent = Math.round(zoom * 100);
  $(side + "-zoom").value = percent;
  $(side + "-zoom-level").value = percent + "%";
}

function saveTurn(path, turn) {
  state.turns[path] = turn;
  save();
}

const left = new PhotoView($("left-image"), zoom => updateZoomReadout("left", zoom), saveTurn);
const right = new PhotoView($("right-image"), zoom => updateZoomReadout("right", zoom), saveTurn);

function photos() {
  const item = currentItem();
  const visible = !usesTimer || started !== null;
  $("photo-prompt").hidden = visible;
  if (usesTimer) {
    $("photo-prompt").textContent = state.runs.some(run => run.active_ms > 0) ?
      "Resume the timer to see the photos." : "Start the timer to see the photos.";
  }
  const leftPath = item.photos[item.left - Number(earlier)];
  const rightPath = item.photos[item.left + 1 + Number(later)];
  left.show(visible ? leftPath : null, state.turns[leftPath] || 0);
  right.show(visible ? rightPath : null, state.turns[rightPath] || 0);
  $("left-title").textContent = visible ? (earlier ? "Earlier photo " : "Left photo ") + photoNumber(leftPath) : "Left Photo";
  $("right-title").textContent = visible ? (later ? "Later photo " : "Right photo ") + photoNumber(rightPath) : "Right Photo";
  for (const side of ["left", "right"]) {
    for (const suffix of ["zoom-out", "zoom", "zoom-in", "fit", "rotate"]) {
      $(side + "-" + suffix).disabled = !visible;
    }
  }
  $("earlier").disabled = !visible || item.left === 0;
  $("later").disabled = !visible || item.left + 2 >= item.photos.length;
  $("earlier").textContent = earlier ? "Back to Left Photo" : "Show Earlier Photo";
  $("later").textContent = later ? "Back to Right Photo" : "Show Later Photo";
}

function photoNumber(path) {
  return Number(path.split("/").at(-1).split(".")[0]);
}

function seek(onlyChecks) {
  for (let step = 1; step < pairs.length; step++) {
    const index = (state.position + step) % pairs.length;
    const [r, p] = pairs[index];
    if (!state.runs[r].answers[p].choice && (!onlyChecks || runs[r][p].check)) return index;
  }
  return -1;
}

function controls() {
  const [r, p] = current();
  const leftInSet = currentRun().answers.filter(answer => !answer.choice).length;
  const totalLeft = state.runs.reduce((sum, run) => sum + run.answers.filter(answer => !answer.choice).length, 0);
  $("progress").textContent = `Set ${r + 1} of ${runs.length} · Pair ${p + 1} of ${runs[r].length} · ` +
    (totalLeft ? `${leftInSet} left in this set · ${totalLeft} left in all` : "All pairs answered");
  $("back").disabled = state.position === 0;
  $("next").disabled = state.position === pairs.length - 1;
  $("unanswered").disabled = seek(false) === -1;
  $("check").hidden = !timed;
  $("check").disabled = seek(true) === -1;
  const ready = !usesTimer || started !== null;
  $("timer-bar").hidden = !usesTimer;
  $("keep").hidden = !timed;
  $("keep").disabled = !ready || !runs[r].some((item, i) => !item.check && !currentRun().answers[i].choice);
  $("undo").disabled = undo === null || !ready;
  if (usesTimer) {
    $("timer").textContent = started !== null ? "Pause Timer (Taking a Break)" :
      state.runs.some(run => run.active_ms > 0) ? "Resume Timer" : "Start Timer";
  }
  $("note").disabled = !ready;
  $("evidence").hidden = !ready || phase === "reference";
  const answer = currentAnswer();
  for (const button of $("choices").children) {
    button.disabled = !ready;
    button.setAttribute("aria-pressed", String(answer.choice === button.dataset.choice));
  }
  photos();
}

function show() {
  earlier = false;
  later = false;
  tick();
  const item = currentItem();
  if (timed) {
    const prefix = item.check ? "Please check this pair." : "You may keep or change this suggestion.";
    const suggestion = item.suggestion ? labels[item.suggestion] : "None for this pair";
    $("evidence").textContent = prefix + " Suggested answer · " + suggestion;
  } else if (phase === "adjudication") {
    $("evidence").textContent = "Earlier choices · " + item.readings.map(choice => labels[choice]).join(" / ");
  }
  $("note").value = currentAnswer().note;
  controls();
}

function go(index) {
  if (index < 0 || index >= pairs.length) return;
  tick();
  state.position = index;
  show();
  save();
}

function apply(changes) {
  const [run] = current();
  undo = {position: state.position, run, changes: changes.map(([index]) => [index, currentRun().answers[index].choice])};
  for (const [index, choice] of changes) currentRun().answers[index].choice = choice;
  tick();
  save();
  controls();
}

for (const [choice, label] of Object.entries(labels)) {
  const button = document.createElement("button");
  button.type = "button";
  button.dataset.choice = choice;
  button.textContent = label;
  button.onclick = () => apply([[current()[1], choice]]);
  $("choices").append(button);
}

$("timer").onclick = () => {
  if (started !== null) pause();
  else {
    // Help text can be read before beginning timed work.
    document.querySelectorAll(".help details").forEach(detail => { detail.open = false; });
    started = performance.now();
    controls();
  }
};
document.addEventListener("visibilitychange", () => { if (document.hidden) pause(); });
window.addEventListener("blur", pause);
window.addEventListener("pagehide", pause);
window.setInterval(() => { if (started !== null) { tick(); save(); } }, 1000);

$("back").onclick = () => go(state.position - 1);
$("next").onclick = () => go(state.position + 1);
$("unanswered").onclick = () => go(seek(false));
$("check").onclick = () => go(seek(true));
$("keep").onclick = () => {
  const items = runs[current()[0]];
  const changes = items.flatMap((item, index) =>
    !item.check && !currentRun().answers[index].choice ? [[index, item.suggestion]] : []);
  apply(changes);
};
$("undo").onclick = () => {
  const previous = undo;
  undo = null;
  for (const [index, choice] of previous.changes) state.runs[previous.run].answers[index].choice = choice;
  go(previous.position);
};
$("note").oninput = () => {
  currentAnswer().note = $("note").value;
  tick();
  save();
};
$("earlier").onclick = () => { earlier = !earlier; photos(); };
$("later").onclick = () => { later = !later; photos(); };
for (const [side, view] of [["left", left], ["right", right]]) {
  $(side + "-zoom").oninput = event => view.scale(Number(event.target.value) / 100);
  $(side + "-zoom-in").onclick = () => view.scale(view.view.zoom * 1.35);
  $(side + "-zoom-out").onclick = () => view.scale(view.view.zoom / 1.35);
  $(side + "-fit").onclick = () => view.fit();
  $(side + "-rotate").onclick = () => view.rotate();
}

$("backup").onclick = () => {
  pause();
  const url = URL.createObjectURL(new Blob([JSON.stringify(state, null, 2)], {type: "application/json"}));
  const link = document.createElement("a");
  link.href = url;
  link.download = filename;
  link.click();
  window.setTimeout(() => URL.revokeObjectURL(url), 1000);
};
$("restore").onclick = () => { pause(); $("backup-file").click(); };
$("backup-file").onchange = async () => {
  const input = $("backup-file");
  const picked = input.files[0];
  input.value = "";
  if (!picked) return;
  let previous;
  try {
    previous = JSON.parse(await picked.text());
    if (!validBackup(previous)) throw new Error();
  } catch {
    status("This file could not be opened. Choose a backup for this review.", true);
    return;
  }
  pause();
  if (state.updated && !window.confirm("Replace the answers in this browser with the selected backup?")) return;
  state = previous;
  undo = null;
  show();
  save();
};

document.querySelectorAll(".help details").forEach(detail => {
  detail.addEventListener("toggle", () => {
    if (detail.open) document.querySelectorAll(".help details[open]").forEach(other => {
      if (other !== detail) other.open = false;
    });
  });
});

show();
if (storageNotice) status(storageNotice, true);
else if (state.updated) status("Answers restored from this browser.");
