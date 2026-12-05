"use strict";

class PhotoView {
  constructor(image, select, saveTurn) {
    this.image = image;
    this.frame = image.parentElement;
    this.select = select;
    this.saveTurn = saveTurn;
    this.path = null;
    this.view = {zoom: 1, x: 0, y: 0, turn: 0};
    this.pointers = new Map();
    image.onload = () => this.draw();
    image.onerror = () => { this.frame.querySelector(".image-error").hidden = false; };
    new ResizeObserver(() => this.draw()).observe(this.frame);
    this.frame.addEventListener("wheel", event => {
      if (!this.path) return;
      event.preventDefault();
      const delta = event.deltaY * (event.deltaMode === 1 ? 16 : event.deltaMode === 2 ? this.frame.clientHeight : 1);
      this.scale(this.view.zoom * Math.exp(-delta * .0025), event.clientX, event.clientY);
    }, {passive: false});
    let gestureZoom = 1;
    this.frame.addEventListener("gesturestart", event => {
      if (!this.path) return;
      event.preventDefault();
      gestureZoom = this.view.zoom;
    });
    this.frame.addEventListener("gesturechange", event => {
      if (!this.path) return;
      event.preventDefault();
      this.scale(gestureZoom * event.scale, event.clientX, event.clientY);
    });
    this.frame.addEventListener("pointerdown", event => {
      if (!this.path || event.button !== 0 || this.pointers.size === 2) return;
      select(this);
      this.frame.setPointerCapture(event.pointerId);
      this.pointers.set(event.pointerId, [event.clientX, event.clientY]);
      this.frame.classList.add("dragging");
    });
    this.frame.addEventListener("pointermove", event => this.move(event));
    this.frame.addEventListener("lostpointercapture", event => {
      this.pointers.delete(event.pointerId);
      if (!this.pointers.size) this.frame.classList.remove("dragging");
    });
  }

  show(path, turn = 0) {
    if (this.path === path && this.view.turn === turn) return;
    this.path = path;
    this.view.turn = turn;
    this.frame.querySelector(".image-error").hidden = true;
    if (path) this.image.src = path;
    else this.image.removeAttribute("src");
    this.fit();
  }

  fit() {
    Object.assign(this.view, {zoom: 1, x: 0, y: 0});
    this.draw();
  }

  rotate() {
    if (!this.path) return;
    this.view.turn = (this.view.turn + 90) % 360;
    this.saveTurn(this.path, this.view.turn);
    this.fit();
  }

  draw() {
    const {naturalWidth, naturalHeight} = this.image;
    const frameWidth = this.frame.clientWidth;
    const frameHeight = this.frame.clientHeight;
    const {turn, zoom} = this.view;
    if (!this.path || !naturalWidth || frameWidth < 24 || frameHeight < 24) return;
    const sideways = turn % 180 !== 0;
    const width = sideways ? naturalHeight : naturalWidth;
    const height = sideways ? naturalWidth : naturalHeight;
    const fit = Math.min((frameWidth - 20) / width, (frameHeight - 20) / height);
    this.image.style.width = naturalWidth * fit + "px";
    this.image.style.height = naturalHeight * fit + "px";
    const limitX = Math.max(0, (width * fit * zoom - frameWidth + 20) / 2);
    const limitY = Math.max(0, (height * fit * zoom - frameHeight + 20) / 2);
    this.view.x = Math.min(limitX, Math.max(-limitX, this.view.x));
    this.view.y = Math.min(limitY, Math.max(-limitY, this.view.y));
    this.image.style.transform =
      `translate(-50%, -50%) translate(${this.view.x}px, ${this.view.y}px) scale(${zoom}) rotate(${turn}deg)`;
    if (zoomReadout.view === this) zoomReadout.update();
  }

  scale(value, clientX, clientY) {
    if (!this.path) return;
    this.select(this);
    const rect = this.frame.getBoundingClientRect();
    const x = clientX == null ? 0 : clientX - rect.left - rect.width / 2;
    const y = clientY == null ? 0 : clientY - rect.top - rect.height / 2;
    const zoom = Math.min(8, Math.max(1, value));
    this.view.x = x + (this.view.x - x) * zoom / this.view.zoom;
    this.view.y = y + (this.view.y - y) * zoom / this.view.zoom;
    this.view.zoom = zoom;
    this.draw();
  }

  move(event) {
    const old = this.pointers.get(event.pointerId);
    if (!old) return;
    const next = [event.clientX, event.clientY];
    this.pointers.set(event.pointerId, next);
    const dx = next[0] - old[0];
    const dy = next[1] - old[1];
    if (this.pointers.size === 2) {
      const [, other] = [...this.pointers].find(([id]) => id !== event.pointerId);
      const before = Math.hypot(old[0] - other[0], old[1] - other[1]);
      const after = Math.hypot(next[0] - other[0], next[1] - other[1]);
      this.view.x += dx / 2;
      this.view.y += dy / 2;
      this.scale(this.view.zoom * after / Math.max(1, before), (next[0] + other[0]) / 2, (next[1] + other[1]) / 2);
    } else {
      this.view.x += dx;
      this.view.y += dy;
      this.draw();
    }
  }
}

const zoomReadout = {
  view: null,
  update() {
    const percent = Math.round(this.view.view.zoom * 100);
    document.getElementById("zoom").value = percent;
    document.getElementById("zoom-level").value = percent + "%";
  }
};
