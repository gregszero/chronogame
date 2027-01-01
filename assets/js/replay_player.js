const TAP_COLORS = {
  found: "#34d399",
  wrong: "#94a3b8",
  ui: "#38bdf8",
  none: "#94a3b8",
}

const HOLD_GAP_MS = 350
const SKIP_IDLE_MS = 3000

export const ReplayPlayer = {
  mounted() {
    this.canvas = this.el.querySelector("canvas")
    this.feedEl = this.el.querySelector("[data-replay-feed]")
    this.ctx = this.canvas.getContext("2d")
    this.frames = []
    this.feed = parseJSON(this.el.dataset.feed) || []
    this.objects = parseJSON(this.el.dataset.objects) || []
    this.events = parseJSON(this.el.dataset.events) || []
    this.mode = "player"
    this.image = null
    this.bounds = parseJSON(this.el.dataset.bounds) || {min_x: 0, min_y: 0, max_x: 1, max_y: 1}
    this.viewport = parseJSON(this.el.dataset.viewport) || {w: 1280, h: 720}
    this.timeMs = parseInt(this.el.dataset.seekMs || "0", 10) || 0
    this.holdExactTime = false
    this.crashMarkers = parseJSON(this.el.dataset.crashMarkers) || []
    this.sdkWarnings = parseJSON(this.el.dataset.sdkWarnings) || []
    this.mapName = this.el.dataset.mapName || this.el.dataset.mapId || "Unknown map"
    this.attemptId = this.el.dataset.attemptId || "—"
    this.playing = false
    this.speed = 1
    this.skipIdle = false
    this.view = null
    this.lastTick = null
    this.loadImage(this.el.dataset.mapUrl)
    this.bindControls()
    this._onDocClick = event => this.onDocumentClick(event)
    this._onDocChange = event => this.onDocumentChange(event)
    document.addEventListener("click", this._onDocClick)
    document.addEventListener("change", this._onDocChange)
    this.handleEvent("replay:frames", payload => this.addFrames(payload))
    this.handleEvent("replay:time", payload => {
      if (this.playing) return
      // Feed and tick seeks set an exact replay time. Ignore coarser analytics
      // cursor updates that would snap away from that time.
      if (this.holdExactTime) return
      this.timeMs = payload.t || 0
      this.draw()
    })
    this.handleEvent("replay:seek", payload => {
      this.timeMs = payload.t || 0
      this.holdExactTime = true
      if (payload.markers) this.crashMarkers = payload.markers
      this.draw()
    })
    this.handleEvent("replay:mode", payload => {
      this.mode = payload.mode === "overview" ? "overview" : "player"
      this.view = null
      this.draw()
    })
    this.resize()
    this._onResize = () => this.resize()
    window.addEventListener("resize", this._onResize)
    this.pushEvent("replay_load", {after_seq: -1})
    this.loop = now => this.tick(now)
    this.raf = requestAnimationFrame(this.loop)
    this.draw()
  },

  destroyed() {
    window.removeEventListener("resize", this._onResize)
    document.removeEventListener("click", this._onDocClick)
    document.removeEventListener("change", this._onDocChange)
    if (this.raf) cancelAnimationFrame(this.raf)
  },

  bindControls() {
    document.querySelectorAll("[data-replay-tick]").forEach(btn => {
      btn.addEventListener("mouseenter", event => this.showTickTooltip(event, btn.dataset.replayTickLabel))
      btn.addEventListener("mouseleave", () => this.hideTickTooltip())
    })
  },

  onDocumentClick(event) {
    const jump = event.target.closest("[data-replay-jump]")
    if (jump) this.jump(jump.dataset.replayJump)
    const tick = event.target.closest("[data-replay-tick]")
    if (tick) this.seek(parseInt(tick.dataset.replayTick || "0", 10))
    if (event.target.closest("#session-play")) this.setPlaying(true)
    if (event.target.closest("#session-pause")) this.setPlaying(false)
    const skip = event.target.closest("[data-replay-skip-idle]")
    if (skip) {
      this.skipIdle = !this.skipIdle
      this.syncSkipIdleButton()
    }
  },

  onDocumentChange(event) {
    if (event.target.closest("#session-speed select")) {
      this.speed = parseFloat(event.target.value) || 1
    }
    if (event.target.closest("#session-scrub input[type=range]")) {
      this.holdExactTime = false
      this.setPlaying(false)
    }
  },

  syncSkipIdleButton() {
    const skip = document.querySelector("[data-replay-skip-idle]")
    if (!skip) return
    skip.classList.toggle("bg-cyan-400", this.skipIdle)
    skip.classList.toggle("text-slate-950", this.skipIdle)
    skip.classList.toggle("font-semibold", this.skipIdle)
  },

  setPlaying(playing) {
    this.playing = playing
    this.lastTick = null
    if (playing) this.holdExactTime = false
  },

  seek(t) {
    this.timeMs = t || 0
    this.holdExactTime = true
    this.setPlaying(false)
    this.pushEvent("replay_jump", {t: this.timeMs})
    this.draw()
  },

  resize() {
    const rect = this.canvas.getBoundingClientRect()
    const dpr = window.devicePixelRatio || 1
    const width = Math.max(640, Math.floor(rect.width * dpr))
    const height = Math.max(360, Math.floor((rect.height || rect.width * 0.62) * dpr))
    if (this.canvas.width !== width || this.canvas.height !== height) {
      this.canvas.width = width
      this.canvas.height = height
    }
    this.draw()
  },

  loadImage(url) {
    if (!url) return
    const img = new Image()
    img.onload = () => {
      this.image = img
      this.draw()
    }
    img.src = url
  },

  addFrames(payload) {
    this.frames = this.frames.concat(payload.frames || [])
    this.frames.sort((a, b) => (a.t || 0) - (b.t || 0))
    if (payload.feed) this.mergeFeed(payload.feed)
    if (payload.objects && payload.objects.length) this.objects = payload.objects
    if (payload.bounds) this.bounds = payload.bounds
    if (payload.viewport) this.viewport = payload.viewport
    if (payload.map_name) this.mapName = payload.map_name
    if (payload.attempt_id) this.attemptId = payload.attempt_id
    if (payload.map_url && (!this.image || this.mapUrl !== payload.map_url)) {
      this.mapUrl = payload.map_url
      this.loadImage(payload.map_url)
    }
    if (!payload.done) this.pushEvent("replay_load", {after_seq: payload.next_seq})
    this.draw()
  },

  mergeFeed(entries) {
    const seen = new Set(this.feed.map(entry => entry.id))
    entries.forEach(entry => {
      if (!seen.has(entry.id)) this.feed.push(entry)
    })
    this.feed.sort((a, b) => (a.t || 0) - (b.t || 0))
  },

  jump(kind) {
    const next = this.frames.find(frame => (frame.t || 0) > this.timeMs && matchesJump(frame, kind))
    if (next) this.seek(next.t || 0)
  },

  tick(now) {
    if (this.playing) {
      if (this.lastTick == null) this.lastTick = now
      const dt = now - this.lastTick
      this.lastTick = now
      this.timeMs += dt * this.speed
      if (this.skipIdle) this.timeMs = skipIdleTime(this.frames, this.feed, this.timeMs)
      const end = durationMs(this.frames, this.feed)
      if (this.timeMs >= end) {
        this.timeMs = end
        this.playing = false
      }
    }
    this.draw()
    this.raf = requestAnimationFrame(this.loop)
  },

  draw() {
    if (!this.ctx) return
    const ctx = this.ctx
    const w = this.canvas.width
    const h = this.canvas.height
    ctx.setTransform(1, 0, 0, 1, 0, 0)
    ctx.clearRect(0, 0, w, h)
    ctx.fillStyle = "#0b1224"
    ctx.fillRect(0, 0, w, h)

    const cam = interpolatedCamera(this.frames, this.timeMs, this.viewport)
    const target =
      this.mode === "player" && cam ? playerView(cam, this.bounds, this.viewport) : overviewView(this.bounds)
    this.view = smoothView(this.view, target)
    this.project = makeProjector(this.view, this.bounds, w, h)

    this.drawMap()
    this.drawTrail()
    this.drawCamera(cam)
    this.drawHints()
    this.drawFinds()
    this.drawTaps()
    this.drawCrashBadge()
    this.drawFeed()
    this.drawHeader()
  },

  drawMap() {
    const ctx = this.ctx
    const box = this.project.box
    if (this.image) {
      ctx.drawImage(this.image, box.x, box.y, box.w, box.h)
    } else {
      ctx.fillStyle = "#10182c"
      ctx.fillRect(box.x, box.y, box.w, box.h)
      ctx.strokeStyle = "rgba(148,163,184,0.35)"
      ctx.lineWidth = 1
      const cols = 8
      const rows = 8
      for (let i = 0; i <= cols; i++) {
        const x = box.x + (box.w * i) / cols
        ctx.beginPath()
        ctx.moveTo(x, box.y)
        ctx.lineTo(x, box.y + box.h)
        ctx.stroke()
      }
      for (let j = 0; j <= rows; j++) {
        const y = box.y + (box.h * j) / rows
        ctx.beginPath()
        ctx.moveTo(box.x, y)
        ctx.lineTo(box.x + box.w, y)
        ctx.stroke()
      }
    }
  },

  drawCamera(cam) {
    if (!cam) return
    const poly = cameraPolygon(cam, this.viewport)
    const ctx = this.ctx
    ctx.save()
    ctx.beginPath()
    poly.forEach((pt, i) => {
      const p = this.project.point(pt[0], pt[1])
      if (i === 0) ctx.moveTo(p.x, p.y)
      else ctx.lineTo(p.x, p.y)
    })
    ctx.closePath()
    ctx.fillStyle = this.mode === "overview" ? "rgba(34, 211, 238, 0.16)" : "rgba(34, 211, 238, 0.08)"
    ctx.fill()
    ctx.strokeStyle = "#67e8f9"
    ctx.lineWidth = this.mode === "overview" ? 4 : 3
    ctx.stroke()
    ctx.restore()
  },

  drawTrail() {
    const taps = this.frames.filter(f => f.k === "tap" && (f.t || 0) <= this.timeMs)
    taps.slice(-18).forEach(tap => {
      const age = this.timeMs - (tap.t || 0)
      if (age > 2800) return
      const alpha = Math.max(0.12, 1 - age / 2800)
      const p = this.project.point(tap.x || 0, tap.y || 0)
      this.ctx.fillStyle = hexAlpha(TAP_COLORS[tap.r] || TAP_COLORS.none, alpha)
      this.ctx.beginPath()
      this.ctx.arc(p.x, p.y, 7, 0, Math.PI * 2)
      this.ctx.fill()
    })
  },

  drawTaps() {
    const taps = this.frames.filter(f => f.k === "tap" && (f.t || 0) <= this.timeMs)
    taps.slice(-8).forEach(tap => {
      const age = this.timeMs - (tap.t || 0)
      const p = this.project.point(tap.x || 0, tap.y || 0)
      const found = tap.r === "found"
      const color = found ? "#34d399" : "#94a3b8"
      if (age < 900) {
        const radius = 12 + age / 18
        this.ctx.strokeStyle = hexAlpha(color, Math.max(0, 1 - age / 900))
        this.ctx.lineWidth = 3
        this.ctx.beginPath()
        this.ctx.arc(p.x, p.y, radius, 0, Math.PI * 2)
        this.ctx.stroke()
      }
      this.ctx.fillStyle = color
      this.ctx.beginPath()
      this.ctx.arc(p.x, p.y, found ? 11 : 9, 0, Math.PI * 2)
      this.ctx.fill()
      if (found) drawCheck(this.ctx, p.x, p.y)
      const name = humanize(tap.obj)
      if (name) drawPill(this.ctx, p.x, p.y - 22, name, found ? "#064e3b" : "#1e293b", "#f8fafc")
    })
  },

  drawHints() {
    const pulse = 16 + Math.sin(this.timeMs / 180) * 4
    this.frames
      .filter(f => f.k === "hint" && (f.t || 0) <= this.timeMs)
      .slice(-4)
      .forEach(hint => {
        if (hint.x == null || hint.y == null) return
        const p = this.project.point(hint.x, hint.y)
        this.ctx.strokeStyle = "#fbbf24"
        this.ctx.lineWidth = 4
        this.ctx.beginPath()
        this.ctx.arc(p.x, p.y, pulse, 0, Math.PI * 2)
        this.ctx.stroke()
        const name = humanize(hint.target)
        if (name) drawPill(this.ctx, p.x, p.y - 28, name, "#78350f", "#fef3c7")
      })
  },

  drawFinds() {
    this.frames
      .filter(f => f.k === "found" && (f.t || 0) <= this.timeMs)
      .forEach(found => {
        const p = this.project.point(found.x || 0, found.y || 0)
        this.ctx.fillStyle = "#34d399"
        this.ctx.beginPath()
        this.ctx.arc(p.x, p.y, 12, 0, Math.PI * 2)
        this.ctx.fill()
        drawCheck(this.ctx, p.x, p.y)
        const name = humanize(found.obj)
        if (name) drawPill(this.ctx, p.x, p.y - 24, name, "#064e3b", "#ecfdf5")
      })
  },

  drawCrashBadge() {
    const active = (this.crashMarkers || []).filter(marker => (marker.t_ms || 0) <= this.timeMs + 50)
    if (active.length === 0) return
    const ctx = this.ctx
    ctx.fillStyle = "rgba(251, 113, 133, 0.94)"
    ctx.fillRect(16, 16, 132, 28)
    ctx.fillStyle = "#0b1224"
    ctx.font = "600 14px ui-sans-serif, system-ui, sans-serif"
    ctx.fillText("Crash nearby", 28, 35)
  },

  drawFeed() {
    if (!this.feedEl) return
    const visible = this.feed.filter(entry => (entry.t || 0) <= this.timeMs + 20)
    const current = visible.length ? visible[visible.length - 1] : null
    const html = this.feed
      .map(entry => {
        const reached = (entry.t || 0) <= this.timeMs + 20
          const active = current && current.id === entry.id
        return `<li>
          <button type="button" data-feed-seek="${entry.t || 0}" data-feed-active="${active ? "true" : "false"}" class="flex w-full items-start gap-2 rounded-lg px-2 py-1.5 text-left ${
            active ? "bg-cyan-400/20 text-white" : reached ? "text-slate-200" : "text-slate-500"
          }">
            <span class="mt-0.5 w-10 shrink-0 font-mono text-xs text-slate-400">${escapeHtml(entry.clock || "0:00")}</span>
            <span class="w-5 shrink-0 text-center">${iconFor(entry.icon || entry.kind)}</span>
            <span>${escapeHtml(entry.text || "")}</span>
          </button>
        </li>`
      })
      .join("")
    if (this.feedEl.dataset.rendered !== html) {
      this.feedEl.innerHTML = html || `<li class="px-2 py-3 text-slate-500">No replay events yet</li>`
      this.feedEl.dataset.rendered = html
      this.feedEl.querySelectorAll("[data-feed-seek]").forEach(btn => {
        btn.addEventListener("click", () => this.seek(parseInt(btn.dataset.feedSeek || "0", 10)))
      })
    }
    const activeBtn = this.feedEl.querySelector("[data-feed-active=true]")
    if (activeBtn) activeBtn.scrollIntoView({block: "nearest"})
  },

  drawHeader() {
    const found = uniqueFound(this.frames, this.timeMs)
    const total = Math.max(found.length, this.objects.length, uniqueTargets(this.frames).length)
    const hints = this.frames.filter(f => f.k === "hint" && (f.t || 0) <= this.timeMs).length
    const attempt = currentAttempt(this.frames, this.timeMs) || this.attemptId
    setText(this.el, "[data-replay-map]", this.mapName)
    setText(this.el, "[data-replay-attempt]", attempt || "—")
    setText(this.el, "[data-replay-found]", String(found.length))
    setText(this.el, "[data-replay-total]", String(total))
    setText(this.el, "[data-replay-hints]", String(hints))
  },

  showTickTooltip(event, label) {
    const tip = document.getElementById("replay-tick-tooltip")
    if (!tip) return
    tip.textContent = label || ""
    tip.style.left = `${Math.min(event.clientX + 12, window.innerWidth - 240)}px`
    tip.style.top = `${Math.max(event.clientY - 36, 8)}px`
    tip.classList.remove("hidden")
  },

  hideTickTooltip() {
    const tip = document.getElementById("replay-tick-tooltip")
    if (tip) tip.classList.add("hidden")
  },
}

function parseJSON(value) {
  try {
    return value ? JSON.parse(value) : null
  } catch (_e) {
    return null
  }
}

function lastFrame(frames, t, kind) {
  for (let i = frames.length - 1; i >= 0; i--) {
    if (frames[i].k === kind && (frames[i].t || 0) <= t) return frames[i]
  }
  return null
}

function nextFrame(frames, t, kind) {
  return frames.find(frame => frame.k === kind && (frame.t || 0) > t) || null
}

function interpolatedCamera(frames, t, viewport) {
  const prev = lastFrame(frames, t, "cam") || frames.find(frame => frame.k === "cam")
  if (!prev) return null
  const next = nextFrame(frames, t, "cam")
  if (!next) return prev
  const gap = (next.t || 0) - (prev.t || 0)
  // Camera samples arrive only when the camera moves. Hold the last sample
  // across idle gaps, and interpolate only across a short moving interval.
  if (gap > HOLD_GAP_MS) return prev
  const span = Math.max(gap, 1)
  const u = Math.min(1, Math.max(0, (t - (prev.t || 0)) / span))
  return lerpCamera(prev, next, u, viewport)
}

function lerpCamera(a, b, u, viewport) {
  const cam = {
    k: "cam",
    t: (a.t || 0) + ((b.t || 0) - (a.t || 0)) * u,
    x: lerp(a.x || 0, b.x || 0, u),
    y: lerp(a.y || 0, b.y || 0, u),
    zoom: lerp(a.zoom || 1, b.zoom || 1, u),
    yaw: lerpAngle(a.yaw || 0, b.yaw || 0, u),
  }
  if (hasFootprint(a) && hasFootprint(b)) {
    cam.fp = a.fp.map((pt, i) => [lerp(pt[0], b.fp[i][0], u), lerp(pt[1], b.fp[i][1], u)])
  } else {
    cam.fp = cameraPolygon(cam, viewport)
  }
  return cam
}

function hasFootprint(cam) {
  return Array.isArray(cam && cam.fp) && cam.fp.length === 4
}

function cameraPolygon(cam, viewport) {
  if (hasFootprint(cam)) return cam.fp
  const zoom = cam.zoom || 1
  const halfW = (viewport.w || 1280) / zoom / 2
  const halfH = (viewport.h || 720) / zoom / 2
  const yaw = ((cam.yaw || 0) * Math.PI) / 180
  const corners = [
    [-halfW, halfH],
    [halfW, halfH],
    [halfW, -halfH],
    [-halfW, -halfH],
  ]
  return corners.map(([x, y]) => {
    const rx = x * Math.cos(yaw) - y * Math.sin(yaw)
    const ry = x * Math.sin(yaw) + y * Math.cos(yaw)
    return [rx + (cam.x || 0), ry + (cam.y || 0)]
  })
}

function overviewView(bounds) {
  return {
    min_x: bounds.min_x,
    min_y: bounds.min_y,
    max_x: bounds.max_x,
    max_y: bounds.max_y,
  }
}

function playerView(cam, bounds, viewport) {
  const poly = cameraPolygon(cam, viewport || {w: 1280, h: 720})
  const xs = poly.map(p => p[0])
  const ys = poly.map(p => p[1])
  const padX = Math.max((Math.max(...xs) - Math.min(...xs)) * 0.04, 0.2)
  const padY = Math.max((Math.max(...ys) - Math.min(...ys)) * 0.04, 0.2)
  return {
    min_x: Math.min(...xs) - padX,
    min_y: Math.min(...ys) - padY,
    max_x: Math.max(...xs) + padX,
    max_y: Math.max(...ys) + padY,
  }
}

function smoothView(current, target) {
  if (!current) return target
  return {
    min_x: lerp(current.min_x, target.min_x, 0.18),
    min_y: lerp(current.min_y, target.min_y, 0.18),
    max_x: lerp(current.max_x, target.max_x, 0.18),
    max_y: lerp(current.max_y, target.max_y, 0.18),
  }
}

function makeProjector(view, bounds, canvasW, canvasH) {
  const spanX = Math.max(view.max_x - view.min_x, 0.001)
  const spanY = Math.max(view.max_y - view.min_y, 0.001)
  const scale = Math.min(canvasW / spanX, canvasH / spanY)
  const w = spanX * scale
  const h = spanY * scale
  const x = (canvasW - w) / 2
  const y = (canvasH - h) / 2
  const mapSpanX = Math.max(bounds.max_x - bounds.min_x, 0.001)
  const mapSpanY = Math.max(bounds.max_y - bounds.min_y, 0.001)
  return {
    box: {
      x: x - ((view.min_x - bounds.min_x) / spanX) * w,
      y: y - ((view.min_y - bounds.min_y) / spanY) * h,
      w: (mapSpanX / spanX) * w,
      h: (mapSpanY / spanY) * h,
    },
    point(wx, wy) {
      return {
        x: x + ((wx - view.min_x) / spanX) * w,
        // North-up: image top = min_y, left = min_x. Canvas y grows downward,
        // so a larger world y sits lower on the screen.
        y: y + ((wy - view.min_y) / spanY) * h,
      }
    },
  }
}

function durationMs(frames, feed) {
  const times = frames.map(f => f.t || 0).concat(feed.map(e => e.t || 0))
  return Math.max(1, ...times)
}

function skipIdleTime(frames, feed, t) {
  const times = frames
    .filter(f => ["tap", "hint", "found", "ui", "state", "cam"].includes(f.k))
    .map(f => f.t || 0)
    .concat(feed.map(e => e.t || 0))
    .sort((a, b) => a - b)
  const next = times.find(mark => mark > t + 40)
  if (next && next - t > SKIP_IDLE_MS) return Math.max(t, next - 200)
  return t
}

function matchesJump(frame, kind) {
  if (kind === "tap") return frame.k === "tap"
  if (kind === "hint") return frame.k === "hint"
  if (kind === "find") return frame.k === "found"
  return false
}

function uniqueFound(frames, t) {
  return [
    ...new Set(
      frames
        .filter(f => f.k === "found" && (f.t || 0) <= t && f.obj)
        .map(f => f.obj)
    ),
  ]
}

function uniqueTargets(frames) {
  return [
    ...new Set(
      frames
        .filter(f => (f.k === "found" && f.obj) || (f.k === "hint" && f.target) || (f.k === "tap" && f.obj))
        .map(f => f.obj || f.target)
    ),
  ]
}

function currentAttempt(frames, t) {
  for (let i = frames.length - 1; i >= 0; i--) {
    if ((frames[i].t || 0) <= t && frames[i].attempt_id) return frames[i].attempt_id
  }
  return null
}

function humanize(value) {
  if (!value) return null
  return String(value)
    .replace(/[_-]+/g, " ")
    .trim()
    .split(/\s+/)
    .map(word => word.charAt(0).toUpperCase() + word.slice(1).toLowerCase())
    .join(" ")
}

function iconFor(kind) {
  if (kind === "find") return "✓"
  if (kind === "miss") return "○"
  if (kind === "hint") return "◉"
  if (kind === "crash") return "!"
  if (kind === "sdk") return "·"
  return "▸"
}

function drawPill(ctx, x, y, text, bg, fg) {
  ctx.font = "600 13px ui-sans-serif, system-ui, sans-serif"
  const width = ctx.measureText(text).width + 16
  const left = x - width / 2
  const top = y - 14
  ctx.fillStyle = bg
  roundRect(ctx, left, top, width, 22, 8)
  ctx.fill()
  ctx.fillStyle = fg
  ctx.fillText(text, left + 8, top + 15)
}

function drawCheck(ctx, x, y) {
  ctx.strokeStyle = "#052e16"
  ctx.lineWidth = 2.4
  ctx.beginPath()
  ctx.moveTo(x - 5, y)
  ctx.lineTo(x - 1, y + 4)
  ctx.lineTo(x + 6, y - 4)
  ctx.stroke()
}

function roundRect(ctx, x, y, w, h, r) {
  ctx.beginPath()
  ctx.moveTo(x + r, y)
  ctx.arcTo(x + w, y, x + w, y + h, r)
  ctx.arcTo(x + w, y + h, x, y + h, r)
  ctx.arcTo(x, y + h, x, y, r)
  ctx.arcTo(x, y, x + w, y, r)
  ctx.closePath()
}

function setText(root, selector, value) {
  const el = root.querySelector(selector)
  if (el) el.textContent = value
}

function escapeHtml(value) {
  return String(value)
    .replace(/&/g, "&amp;")
    .replace(/</g, "&lt;")
    .replace(/>/g, "&gt;")
}

function lerp(a, b, u) {
  return a + (b - a) * u
}

function lerpAngle(a, b, u) {
  let delta = ((b - a + 540) % 360) - 180
  return a + delta * u
}

function hexAlpha(hex, alpha) {
  const n = parseInt(hex.slice(1), 16)
  const r = (n >> 16) & 255
  const g = (n >> 8) & 255
  const b = n & 255
  return `rgba(${r},${g},${b},${alpha})`
}
