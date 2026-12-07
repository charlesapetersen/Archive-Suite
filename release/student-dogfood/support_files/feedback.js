"use strict";

const byId = (id) => document.getElementById(id);
const fields = ["tester", "devices", "versions", "summary"];
const choices = ["To try", "Done", "Stuck", "Skipped", "Not sure"];
const steps = [...document.querySelectorAll("[data-step]")];
const columnNames = [...document.querySelectorAll("thead th")].map((cell) => cell.textContent);
const emptyRow = () => columnNames.map(() => "");
const newState = () => ({
  details: fields.map(() => ""),
  steps: steps.map(() => choices[0]),
  rows: [emptyRow()],
});

const storageKey = "archive-suite-student-trial:" + location.pathname;
let state = newState();
let beforeEdit = null;
let history = [];

function parseBackup(contents) {
  const data = JSON.parse(contents);
  const stringList = (list, length) =>
    Array.isArray(list) && list.length === length && list.every((value) => typeof value === "string");
  if (!data || !stringList(data.details, fields.length) || !stringList(data.steps, steps.length) ||
      !data.steps.every((value) => choices.includes(value)) || !Array.isArray(data.rows) ||
      !data.rows.length || !data.rows.every((row) => stringList(row, columnNames.length))) {
    throw new Error("This file is not a trial backup.");
  }
  return data;
}

function status(message) {
  byId("saved").textContent = message;
}

function save() {
  try {
    localStorage.setItem(storageKey, JSON.stringify(state));
    const time = new Date().toLocaleTimeString([], {hour: "numeric", minute: "2-digit"});
    status("Saved automatically at " + time);
  } catch {
    status("Automatic saving is unavailable. Click Save Backup File before closing.");
  }
  updateProgress();
}

function updateProgress() {
  const reviewed = state.steps.filter((step) => step !== choices[0]).length;
  byId("progress").textContent = reviewed + " of " + steps.length + " steps reviewed";
  byId("undo").disabled = history.length === 0;
  byId("remove").disabled = state.rows.length === 1;
}

function remember(snapshot = JSON.stringify(state)) {
  history.push(snapshot);
  if (history.length > 30) history.shift();
}

function bindText(input, values, index) {
  input.value = values[index];
  input.addEventListener("focus", () => { beforeEdit = JSON.stringify(state); });
  input.addEventListener("input", () => {
    if (beforeEdit !== null) {
      remember(beforeEdit);
      beforeEdit = null;
    }
    values[index] = input.value;
    save();
  });
}

function drawRows() {
  const body = byId("feedback-rows");
  body.replaceChildren();
  state.rows.forEach((row, index) => {
    const tr = body.insertRow();
    columnNames.forEach((name, column) => {
      const cell = tr.insertCell();
      const input = document.createElement(column === 0 ? "input" : "textarea");
      input.id = "row-" + index + "-" + column;
      input.rows = 3;
      input.setAttribute("aria-label", "Feedback row " + (index + 1) + ", " + name);
      const label = document.createElement("label");
      label.htmlFor = input.id;
      label.textContent = name;
      cell.append(label, input);
      bindText(input, row, column);
    });
  });
}

function draw() {
  beforeEdit = null;
  fields.forEach((name, index) => {
    const input = byId(name);
    input.replaceWith(input.cloneNode(false));
    bindText(byId(name), state.details, index);
  });
  steps.forEach((select, index) => { select.value = state.steps[index]; });
  drawRows();
  updateProgress();
}

function download(filename, contents) {
  const url = URL.createObjectURL(new Blob([contents], {type: "text/plain;charset=utf-8"}));
  const link = document.createElement("a");
  link.href = url;
  link.download = filename;
  link.click();
  window.setTimeout(() => URL.revokeObjectURL(url), 1000);
}

function feedbackText() {
  const lines = ["Archive Suite feedback", ""];
  const labels = ["Name or initials", "Devices and systems", "App versions", "General feedback"];
  labels.forEach((label, index) => lines.push(label + ": " + state.details[index]));
  lines.push("");
  state.steps.forEach((step, index) => lines.push("Step " + (index + 1) + ": " + step));
  state.rows.filter((row) => row.some((value) => value.trim())).forEach((row, index) => {
    lines.push("", "Feedback " + (index + 1));
    columnNames.forEach((label, column) => lines.push(label + ": " + row[column]));
  });
  return lines.join("\n") + "\n";
}

try {
  const previous = localStorage.getItem(storageKey);
  if (previous) {
    state = parseBackup(previous);
    status("Your saved work is here.");
  }
} catch {
  status("Saved work could not be opened here. Use Load Previous Backup or start a new trial.");
}

steps.forEach((select, index) => {
  choices.forEach((choice) => select.add(new Option(choice)));
  select.addEventListener("change", () => {
    remember();
    state.steps[index] = select.value;
    save();
  });
});

byId("add").addEventListener("click", () => {
  remember();
  state.rows.push(emptyRow());
  drawRows();
  save();
  byId("row-" + (state.rows.length - 1) + "-0").focus();
});

byId("remove").addEventListener("click", () => {
  remember();
  state.rows.pop();
  drawRows();
  save();
});

byId("undo").addEventListener("click", () => {
  state = parseBackup(history.pop());
  draw();
  save();
});

byId("download").addEventListener("click", () => {
  download("Archive Suite Feedback.txt", feedbackText());
  status("Download started. Look for Archive Suite Feedback.txt.");
});

byId("backup").addEventListener("click", () => {
  download("Archive Suite Feedback Backup.txt", JSON.stringify(state, null, 2));
  status("Download started. Keep Archive Suite Feedback Backup.txt for yourself.");
});

byId("load").addEventListener("click", () => {
  if (window.confirm("Loading a backup will replace the answers on this page. Continue?")) {
    byId("backup-file").click();
  }
});

byId("backup-file").addEventListener("change", async (event) => {
  const [backup] = event.target.files;
  try {
    if (backup) {
      const restored = parseBackup(await backup.text());
      remember();
      state = restored;
      draw();
      save();
    }
  } catch {
    status("That backup could not be opened. Choose Archive Suite Feedback Backup.txt.");
  } finally {
    event.target.value = "";
  }
});

document.querySelector('a[href="#rules"]').addEventListener("click", () => {
  byId("rules").open = true;
});

draw();
