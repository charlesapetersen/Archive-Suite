"use strict";

const {items, build, storageKey, filename} = window.assignment;
const $ = id => document.getElementById(id);
const currentPage = () => items[pageIndex];
const currentPlace = () => currentPage().places[questionIndex];
const hasAnswer = (page, slot) => Object.hasOwn(answers[page.page] || {}, slot);
const notesKey = () => currentPage().page + "/" + currentPlace().id;
const controls = [
  ["1", "No text"], ["2", "A few words"], ["3", "A page of text"],
];
let pageIndex = 0;
let questionIndex = 0;
let lastAnswer;
let answers = {_build: build, _notes: {}, _turns: {}};

function readBackup(text) {
  const data = JSON.parse(text);
  if (data?._build !== build) throw new Error("Choose a backup for this newspaper review.");
  const result = {_build: build, _notes: {}, _turns: {}};
  function readNote(key) {
    const note = data._notes?.[key];
    if (typeof note === "string" && note) result._notes[key] = note;
  }
  readNote("_sheet");
  for (const page of items) {
    const stored = data[page.page];
    const restored = {};
    if (page.ask_text && ["1", "2", "3"].includes(stored?._text)) restored._text = stored._text;
    readNote(page.page);
    for (const place of page.places) {
      readNote(page.page + "/" + place.id);
      const value = stored?.[place.id];
      const choices = place.kind === "control" ? ["y"] : ["1", "2", "either"];
      if (place.kind === "listed" || value === undefined) continue;
      if (typeof value !== "string" || (!choices.includes(value) && !value.startsWith("="))) {
        throw new Error("This backup contains an answer the review cannot read.");
      }
      restored[place.id] = value;
    }
    if (Object.keys(restored).length) result[page.page] = restored;
    const angle = data._turns?.[page.page];
    if ([90, 180, 270].includes(angle)) result._turns[page.page] = angle;
  }
  result._position = data._position;
  return result;
}

function status(message, warning = false) {
  $("save-status").textContent = message;
  $("save-status").classList.toggle("warning", warning);
}

function resumePosition() {
  pageIndex = Math.max(0, items.findIndex(page => page.page === answers._position?.page));
  questionIndex = Math.max(0, currentPage().places.findIndex(place => place.id === answers._position?.question));
}

try {
  const stored = localStorage.getItem(storageKey);
  if (stored) {
    answers = readBackup(stored);
    resumePosition();
    status("Saved work opened from this browser.");
  }
} catch {
  status("Saved work couldn’t open. Use Load Previous Backup if you have a copy.", true);
}

function save() {
  answers._position = {page: currentPage().page, question: currentPlace()?.id};
  try {
    localStorage.setItem(storageKey, JSON.stringify(answers));
    const time = new Date().toLocaleTimeString([], {hour: "numeric", minute: "2-digit"});
    status("Saved automatically at " + time);
    return true;
  } catch {
    status("This browser couldn’t save. Use Save Backup File before closing.", true);
    return false;
  }
}

$("backup").onclick = () => {
  const url = URL.createObjectURL(new Blob([JSON.stringify(answers, null, 1)], {type: "application/json"}));
  const link = document.createElement("a");
  link.href = url;
  link.download = filename;
  link.click();
  setTimeout(() => URL.revokeObjectURL(url), 1000);
};
$("restore").onclick = () => $("backup-file").click();
$("backup-file").onchange = async event => {
  const file = event.target.files[0];
  event.target.value = "";
  if (!file) return;
  let restored;
  try {
    restored = readBackup(await file.text());
  } catch (error) {
    status(error instanceof SyntaxError ? "That file couldn’t be read. Choose a saved backup." : error.message, true);
    return;
  }
  const workExists = Object.keys(answers._notes).length || Object.keys(answers._turns).length
    || items.some(page => Object.keys(answers[page.page] || {}).length);
  if (workExists && !confirm("Replace the answers and notes currently open with this backup?")) return;
  answers = restored;
  lastAnswer = undefined;
  resumePosition();
  resetView();
  renderPage();
  save();
};

function element(tag, text, className) {
  const node = document.createElement(tag);
  if (text !== undefined) node.textContent = text;
  if (className) node.className = className;
  return node;
}

function action(label, onClick, className, pressed) {
  const button = element("button", label, className);
  button.type = "button";
  button.onclick = onClick;
  if (pressed !== undefined) button.setAttribute("aria-pressed", pressed);
  return button;
}

function unanswered(page) {
  return page.places.filter(place => place.kind !== "listed" && !hasAnswer(page, place.id));
}

function showProgress() {
  const page = currentPage();
  const remaining = unanswered(page).length + Number(page.ask_text && !hasAnswer(page, "_text"));
  const left = remaining === 1 ? "1 question left on this page" : remaining + " questions left on this page";
  $("progress").textContent = "Page " + (pageIndex + 1) + " of " + items.length + " · " + left;
  $("undo").disabled = !lastAnswer;
  const next = items.some(item => unanswered(item).length || (item.ask_text && !hasAnswer(item, "_text")));
  $("unanswered").disabled = !next;
  if (!next) $("progress").textContent += " · Review complete";
}

function writeNote(key, value) {
  if (value) answers._notes[key] = value;
  else delete answers._notes[key];
  save();
}

function recordAnswer(slot, value) {
  const page = currentPage().page;
  answers[page] ??= {};
  lastAnswer = {pageIndex, questionIndex, page, slot, value: answers[page][slot]};
  answers[page][slot] = value;
  if (slot !== "_text") questionIndex = Math.min(questionIndex + 1, currentPage().places.length - 1);
  save();
  renderQuestion(true);
  if (slot !== "_text" && view.zoom > 1) centerHighlight();
}

function renderQuestion(focus = false) {
  const page = currentPage();
  const place = currentPlace();
  const question = $("question");
  const heading = element("h2", place ? "Question " + (questionIndex + 1) + " of " + page.places.length : "No words to review");
  heading.tabIndex = -1;
  question.replaceChildren(heading);
  if (page.ask_text) {
    const choices = element("div", undefined, "question-actions");
    choices.append(...controls.map(([value, label]) =>
      action(label, () => recordAnswer("_text", value), "", answers[page.page]?._text === value)));
    question.append(element("p", "How much text is on this page?"), choices);
  }
  if (place) renderPlace(question, page, place);
  $("previous-question").disabled = questionIndex === 0;
  $("next-question").disabled = questionIndex + 1 >= page.places.length;
  showProgress();
  drawHighlight();
  if (focus) heading.focus({preventScroll: true});
  if (focus) document.querySelector(".questions").scrollTop = 0;
}

function renderPlace(parent, page, place) {
  const answer = answers[page.page]?.[place.id];
  const unsure = place.kind === "control" ? "=[illegible]" : "either";
  if (!place.box) {
    const where = place.at == null ? "Use the nearby words below." : "Look about " + place.at + "% of the way through the text.";
    parent.append(element("p", "There’s no outline for this question. " + where));
  }
  if (place.left || place.right) {
    const context = element("p", undefined, "context");
    context.append("Nearby words: … " + place.left + " ", element("strong", "[words to check]"), " " + place.right + " …");
    parent.append(context);
  }
  const choices = element("div", undefined, "choices");
  if (place.kind === "dispute") {
    parent.append(element("p", "Which reading matches the photograph?"));
    place.texts.forEach((text, index) => {
      const value = String(index + 1);
      choices.append(action(value + ". " + (text || "No words here"), () => recordAnswer(place.id, value), "reading", answer === value));
    });
  } else {
    const reading = place.texts[0] || "No words here";
    parent.append(element("p", place.kind === "control" ? "Does this reading match the photograph?" : "Reading already recorded"));
    choices.append(element("p", reading, "reading"));
    if (place.kind === "control") {
      choices.append(action("Matches the Page", () => recordAnswer(place.id, "y"), "", answer === "y"));
    }
  }
  parent.append(choices);
  if (place.kind !== "listed") {
    const typed = answer?.startsWith("=") && answer !== unsure;
    const actions = element("div", undefined, "question-actions");
    actions.append(action("Type the Words", () => showEditor(parent, place, typed ? answer.slice(1) : ""), "", typed === true),
      action("Not Sure / Hard to Read", () => recordAnswer(place.id, unsure), "", answer === unsure));
    parent.append(actions);
    if (typed) parent.append(element("p", "Your words: " + (answer.slice(1) || "No words here"), "reading"));
    parent.append(element("div", undefined, "editor"));
  }
  const noteLabel = element("label", "Add a note (optional)");
  noteLabel.htmlFor = "question-note";
  const note = element("textarea");
  note.id = "question-note";
  note.rows = 2;
  note.value = answers._notes[notesKey()] || "";
  note.oninput = () => writeNote(notesKey(), note.value);
  parent.append(noteLabel, note);
}

function showEditor(parent, place, value) {
  const editor = parent.querySelector(".editor");
  const label = element("label", "Enter the words as printed. Leave blank only if there are no words here.");
  label.htmlFor = "typed-answer";
  const field = element("textarea");
  field.id = "typed-answer";
  field.rows = 3;
  field.value = value;
  const buttons = element("div", undefined, "question-actions");
  buttons.append(action("Save Typed Words", () => recordAnswer(place.id, "=" + field.value.trim()), "primary"),
    action("Cancel", () => {
      editor.replaceChildren();
      parent.querySelector(".question-actions button").focus();
    }));
  editor.replaceChildren(label, field, buttons);
  field.focus();
}

function renderPage() {
  const page = currentPage();
  $("page-select").value = pageIndex;
  $("previous-page").disabled = pageIndex === 0;
  $("next-page").disabled = pageIndex === items.length - 1;
  $("page-note").value = answers._notes[page.page] || "";
  $("review-note").value = answers._notes._sheet || "";
  $("page-fields").replaceChildren(...page.fields.flatMap(([name, value]) => [element("dt", name), element("dd", value)]));
  const image = $("page-image");
  if (image.getAttribute("src") !== page.img) {
    $("image-error").hidden = true;
    image.src = page.img;
  } else layoutPhoto();
  renderQuestion();
  document.querySelector(".questions").scrollTop = 0;
}

function showPage(index, question = 0) {
  if (pageIndex !== index) resetView();
  pageIndex = index;
  questionIndex = question;
  renderPage();
  save();
}

function goToQuestion(index) {
  questionIndex = index;
  renderQuestion(true);
  if (view.zoom > 1) centerHighlight();
  save();
}

$("page-select").replaceChildren(...items.map((_, index) => {
  const option = element("option", String(index + 1));
  option.value = index;
  return option;
}));
$("page-select").onchange = event => showPage(Number(event.target.value));
$("previous-page").onclick = () => showPage(pageIndex - 1);
$("next-page").onclick = () => showPage(pageIndex + 1);
$("previous-question").onclick = () => goToQuestion(questionIndex - 1);
$("next-question").onclick = () => goToQuestion(questionIndex + 1);
$("page-note").oninput = event => writeNote(currentPage().page, event.target.value);
$("review-note").oninput = event => writeNote("_sheet", event.target.value);
$("unanswered").onclick = () => {
  for (let offset = 0; offset < items.length; offset++) {
    const index = (pageIndex + offset) % items.length;
    const page = items[index];
    if (page.ask_text && !hasAnswer(page, "_text")) return showPage(index);
    const question = unanswered(page)[0];
    if (question) {
      showPage(index, page.places.indexOf(question));
      if (view.zoom > 1) centerHighlight();
      return;
    }
  }
};
$("undo").onclick = () => {
  const {pageIndex: index, questionIndex: question, page, slot, value} = lastAnswer;
  if (value === undefined) delete answers[page][slot];
  else answers[page][slot] = value;
  lastAnswer = undefined;
  showPage(index, question);
  if (view.zoom > 1) centerHighlight();
};

// The photo and its outline share an unrotated coordinate space and a single transform.
const viewer = $("viewer");
const image = $("page-image");
const layer = $("photo-layer");
const view = {zoom: 1, x: 0, y: 0, width: 0, height: 0};
let boxesVisible = true;
const turn = () => (currentPage().turn + (answers._turns[currentPage().page] || 0)) % 360;

function layoutPhoto() {
  if (!image.naturalWidth) return;
  const sideways = turn() % 180 !== 0;
  const width = sideways ? image.naturalHeight : image.naturalWidth;
  const height = sideways ? image.naturalWidth : image.naturalHeight;
  const fit = Math.min((viewer.clientWidth - 24) / width, (viewer.clientHeight - 24) / height);
  view.width = image.naturalWidth * fit;
  view.height = image.naturalHeight * fit;
  layer.style.width = view.width + "px";
  layer.style.height = view.height + "px";
  drawPhoto();
}

function drawPhoto() {
  const sideways = turn() % 180 !== 0;
  const maxX = Math.max(0, ((sideways ? view.height : view.width) * view.zoom - viewer.clientWidth + 24) / 2);
  const maxY = Math.max(0, ((sideways ? view.width : view.height) * view.zoom - viewer.clientHeight + 24) / 2);
  view.x = Math.min(maxX, Math.max(-maxX, view.x));
  view.y = Math.min(maxY, Math.max(-maxY, view.y));
  layer.style.transform = `translate(-50%, -50%) translate(${view.x}px, ${view.y}px) scale(${view.zoom}) rotate(${turn()}deg)`;
  layer.style.setProperty("--photo-zoom", view.zoom);
  const percent = Math.round(view.zoom * 100);
  $("zoom").value = percent;
  $("zoom-level").value = percent + "%";
}

function resetView() {
  Object.assign(view, {zoom: 1, x: 0, y: 0});
}

function zoomTo(value, clientX, clientY) {
  const rect = viewer.getBoundingClientRect();
  const x = clientX == null ? 0 : clientX - rect.left - rect.width / 2;
  const y = clientY == null ? 0 : clientY - rect.top - rect.height / 2;
  const zoom = Math.min(16, Math.max(1, value));
  view.x = x + (view.x - x) * zoom / view.zoom;
  view.y = y + (view.y - y) * zoom / view.zoom;
  view.zoom = zoom;
  drawPhoto();
}

function drawHighlight() {
  const box = currentPlace()?.box;
  const highlight = $("highlight");
  highlight.hidden = !box || !boxesVisible;
  $("zoom-place").disabled = !box || !boxesVisible;
  if (box) {
    ["left", "top", "width", "height"].forEach((property, index) => {
      highlight.style[property] = box[index] * 100 + "%";
    });
  }
}

function centerHighlight() {
  const box = currentPlace()?.box;
  if (!box) return;
  const [left, top, width, height] = box;
  const x = (left + width / 2 - .5) * view.width * view.zoom;
  const y = (top + height / 2 - .5) * view.height * view.zoom;
  const angle = turn() * Math.PI / 180;
  view.x = -(x * Math.cos(angle) - y * Math.sin(angle));
  view.y = -(x * Math.sin(angle) + y * Math.cos(angle));
  drawPhoto();
}

$("zoom").oninput = event => zoomTo(Number(event.target.value) / 100);
$("zoom-in").onclick = () => zoomTo(view.zoom * 1.35);
$("zoom-out").onclick = () => zoomTo(view.zoom / 1.35);
$("fit").onclick = () => { resetView(); drawPhoto(); };
$("zoom-place").onclick = () => {
  const [, , width, height] = currentPlace().box;
  const sideways = turn() % 180 !== 0;
  const w = width * view.width;
  const h = height * view.height;
  view.zoom = Math.min(16, Math.max(1, Math.min(viewer.clientWidth * .7 / (sideways ? h : w),
    viewer.clientHeight * .6 / (sideways ? w : h))));
  centerHighlight();
};
$("rotate").onclick = () => {
  const page = currentPage().page;
  answers._turns[page] = ((answers._turns[page] || 0) + 90) % 360;
  layoutPhoto();
  if (view.zoom > 1) centerHighlight();
  save();
};
$("boxes").onclick = () => {
  boxesVisible = !boxesVisible;
  $("boxes").textContent = boxesVisible ? "Hide Boxes" : "Show Boxes";
  drawHighlight();
};
image.onload = layoutPhoto;
image.onerror = () => { $("image-error").hidden = false; };
new ResizeObserver(layoutPhoto).observe(viewer);

viewer.addEventListener("wheel", event => {
  event.preventDefault();
  const delta = event.deltaY * (event.deltaMode === 1 ? 16 : event.deltaMode === 2 ? viewer.clientHeight : 1);
  zoomTo(view.zoom * Math.exp(-delta * .0025), event.clientX, event.clientY);
}, {passive: false});
let gestureZoom = 1;
viewer.addEventListener("gesturestart", event => {
  event.preventDefault();
  gestureZoom = view.zoom;
});
viewer.addEventListener("gesturechange", event => {
  event.preventDefault();
  zoomTo(gestureZoom * event.scale, event.clientX, event.clientY);
});
const pointers = new Map();
viewer.addEventListener("pointerdown", event => {
  if (event.button !== 0 || pointers.size === 2) return;
  viewer.setPointerCapture(event.pointerId);
  pointers.set(event.pointerId, [event.clientX, event.clientY]);
  viewer.classList.add("dragging");
});
viewer.addEventListener("pointermove", event => {
  const old = pointers.get(event.pointerId);
  if (!old) return;
  const next = [event.clientX, event.clientY];
  pointers.set(event.pointerId, next);
  const dx = next[0] - old[0];
  const dy = next[1] - old[1];
  if (pointers.size === 2) {
    const other = [...pointers.entries()].find(([id]) => id !== event.pointerId)[1];
    const before = Math.hypot(old[0] - other[0], old[1] - other[1]);
    const after = Math.hypot(next[0] - other[0], next[1] - other[1]);
    view.x += dx / 2;
    view.y += dy / 2;
    zoomTo(view.zoom * after / Math.max(1, before), (next[0] + other[0]) / 2, (next[1] + other[1]) / 2);
  } else {
    view.x += dx;
    view.y += dy;
    drawPhoto();
  }
});
viewer.addEventListener("lostpointercapture", event => {
  pointers.delete(event.pointerId);
  if (!pointers.size) viewer.classList.remove("dragging");
});

renderPage();
