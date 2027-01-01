const TAP_COLORS = {
  found: "#34d399",
  wrong: "#fb7185",
  ui: "#38bdf8",
  none: "#94a3b8",
}

export const ReplayPlayer = {
  mounted() {
    this.canvas = this.el.querySelector("canvas")
    this.log = this.el.querySelector("[data-replay-log]")
    this.ctx = this.canvas.getContext("2d")
    this.frames = []
    this.mode = "overview"
    this.follow = false
    this.image = null
    this.bounds = parseJSON(this.el.dataset.bounds) || {min_x: 0, min_y: 0, max_x: 1, max_y: 1}
    this.viewport = parseJSON(this.el.dataset.viewport) || {w: 1280, h: 720}
    this.timeMs = parseInt(this.el.dataset.seekMs || "0", 10) || 0
    this.crashMarkers = parseJSON(this.el.dataset.crashMarkers) || []
    this.loadImage(this.el.dataset.mapUrl)
    this.handleEvent("replay:frames", payload => this.addFrames(payload))
    this.handleEvent("replay:time", payload => {
      this.timeMs = payload.t || 0
      this.draw()
    })
    this.handleEvent("replay:seek", payload => {
      this.timeMs = payload.t || 0
      if (payload.markers) this.crashMarkers = payload.markers
      this.draw()
    })
    this.handleEvent("replay:mode", payload => {
      this.follow = payload.follow === true
      this.draw()
    })
    document.querySelectorAll("[data-replay-jump]").forEach(btn => {
      btn.addEventListener("click", () => this.jump(btn.dataset.replayJump))
    })
    this.pushEvent("replay_load", {after_seq: -1})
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
    if (payload.bounds) this.bounds = payload.bounds
    if (payload.viewport) this.viewport = payload.viewport
    if (payload.map_url && (!this.image || this.mapUrl !== payload.map_url)) {
      this.mapUrl = payload.map_url
      this.loadImage(payload.map_url)
    }
    if (!payload.done) this.pushEvent("replay_load", {after_seq: payload.next_seq})
    this.draw()
  },

  jump(kind) {
    const next = this.frames.find(frame => (frame.t || 0) > this.timeMs && matchesJump(frame, kind))
    if (next) this.pushEvent("replay_jump", {t: next.t || 0})
  },

  draw() {
    const ctx = this.ctx
    const w = this.canvas.width
    const h = this.canvas.height
    ctx.setTransform(1, 0, 0, 1, 0, 0)
    ctx.clearRect(0, 0, w, h)
    ctx.fillStyle = "#0b1224"
    ctx.fillRect(0, 0, w, h)

    const cam = lastFrame(this.frames, this.timeMs, "cam")
    if (this.follow && cam) this.applyFollow(cam, w, h)
    else this.applyOverview(w, h)

    this.drawMap()
    this.drawTrail()
    this.drawCamera(cam)
    this.drawHints()
    this.drawFinds()
    this.drawGesture()
    this.drawCrashMarkers()
    this.drawLog()
    ctx.setTransform(1, 0, 0, 1, 0, 0)
  },

  applyOverview(w, h) {
    const b = this.bounds
    const sx = w / Math.max(b.max_x - b.min_x, 0.001)
    const sy = h / Math.max(b.max_y - b.min_y, 0.001)
    const scale = Math.min(sx, sy)
    this.ctx.translate(w / 2, h / 2)
    this.ctx.scale(scale, scale)
    this.ctx.translate(-(b.min_x + b.max_x) / 2, -(b.min_y + b.max_y) / 2)
  },

  applyFollow(cam, w, h) {
    const fp = cameraPolygon(cam, this.viewport)
    const cx = cam.x || 0
    const cy = cam.y || 0
    const yaw = ((cam.yaw || 0) * Math.PI) / 180
    this.ctx.translate(w / 2, h / 2)
    this.ctx.rotate(yaw)
    const span = polygonSpan(fp) || 10
    const scale = Math.min(w, h) / span
    this.ctx.scale(scale, scale)
    this.ctx.translate(-cx, -cy)
  },

  drawMap() {
    const b = this.bounds
    if (this.image) {
      this.ctx.save()
      this.ctx.translate(b.min_x, b.min_y)
      this.ctx.drawImage(this.image, 0, 0, b.max_x - b.min_x, b.max_y - b.min_y)
      this.ctx.restore()
    } else {
      this.ctx.strokeStyle = "rgba(148,163,184,0.35)"
      this.ctx.lineWidth = 0.05
      for (let x = Math.floor(b.min_x); x <= b.max_x; x += 1) {
        this.ctx.beginPath()
        this.ctx.moveTo(x, b.min_y)
        this.ctx.lineTo(x, b.max_y)
        this.ctx.stroke()
      }
      for (let y = Math.floor(b.min_y); y <= b.max_y; y += 1) {
        this.ctx.beginPath()
        this.ctx.moveTo(b.min_x, y)
        this.ctx.lineTo(b.max_x, y)
        this.ctx.stroke()
      }
    }
  },

  drawCamera(cam) {
    if (!cam) return
    const poly = cameraPolygon(cam, this.viewport)
    this.ctx.strokeStyle = "#22d3ee"
    this.ctx.lineWidth = 0.08
    this.ctx.beginPath()
    poly.forEach((pt, i) => (i === 0 ? this.ctx.moveTo(pt[0], pt[1]) : this.ctx.lineTo(pt[0], pt[1])))
    this.ctx.closePath()
    this.ctx.stroke()
  },

  drawTrail() {
    const taps = this.frames.filter(f => f.k === "tap" && (f.t || 0) <= this.timeMs)
    taps.slice(-24).forEach(tap => {
      const age = this.timeMs - (tap.t || 0)
      const alpha = Math.max(0.15, 1 - age / 4000)
      this.ctx.fillStyle = hexAlpha(TAP_COLORS[tap.r] || TAP_COLORS.none, alpha)
      this.ctx.beginPath()
      this.ctx.arc(tap.x || 0, tap.y || 0, 0.18, 0, Math.PI * 2)
      this.ctx.fill()
    })
  },

  drawHints() {
    this.frames
      .filter(f => f.k === "hint" && (f.t || 0) <= this.timeMs)
      .slice(-6)
      .forEach(hint => {
        if (hint.x == null || hint.y == null) return
        this.ctx.strokeStyle = "#fbbf24"
        this.ctx.lineWidth = 0.08
        this.ctx.beginPath()
        this.ctx.arc(hint.x, hint.y, 0.35, 0, Math.PI * 2)
        this.ctx.stroke()
      })
  },

  drawFinds() {
    this.frames
      .filter(f => f.k === "found" && (f.t || 0) <= this.timeMs)
      .forEach(found => {
        this.ctx.fillStyle = "#a3e635"
        this.ctx.fillRect((found.x || 0) - 0.12, (found.y || 0) - 0.12, 0.24, 0.24)
      })
  },

  drawGesture() {
    const pinch = lastFrame(this.frames, this.timeMs, "pinch_start")
    const pinchEnd = lastFrame(this.frames, this.timeMs, "pinch_end")
    if (pinch && (!pinchEnd || (pinchEnd.t || 0) < (pinch.t || 0))) {
      this.ctx.fillStyle = "#e879f9"
      this.ctx.fillText("", 0, 0)
    }
  },

  drawCrashMarkers() {
    const ctx = this.ctx
    ctx.save()
    ctx.setTransform(1, 0, 0, 1, 0, 0)
    const active = (this.crashMarkers || []).filter(marker => (marker.t_ms || 0) <= this.timeMs + 50)
    if (active.length > 0) {
      ctx.fillStyle = "rgba(251, 113, 133, 0.92)"
      ctx.fillRect(12, 12, 118, 24)
      ctx.fillStyle = "#0b1224"
      ctx.font = "12px sans-serif"
      ctx.fillText("Crash nearby", 22, 28)
    }
    ctx.restore()
  },

  drawLog() {
    if (!this.log) return
    const crashRows = (this.crashMarkers || [])
      .filter(marker => (marker.t_ms || 0) <= this.timeMs + 50)
      .map(marker => `${marker.t_ms || 0}ms crash ${marker.title || marker.event_id || ""}`)
    const rows = this.frames
      .filter(f => (f.t || 0) <= this.timeMs && ["ui", "state", "hint", "found", "marker"].includes(f.k))
      .slice(-12)
      .map(f => `${f.t || 0}ms ${labelFor(f)}`)
    this.log.textContent = crashRows.concat(rows).join("\n") || "No UI events yet"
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

function cameraPolygon(cam, viewport) {
  if (Array.isArray(cam.fp) && cam.fp.length === 4) return cam.fp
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

function polygonSpan(fp) {
  const xs = fp.map(p => p[0])
  const ys = fp.map(p => p[1])
  return Math.max(Math.max(...xs) - Math.min(...xs), Math.max(...ys) - Math.min(...ys))
}

function matchesJump(frame, kind) {
  if (kind === "tap") return frame.k === "tap"
  if (kind === "hint") return frame.k === "hint"
  if (kind === "find") return frame.k === "found"
  return false
}

function labelFor(frame) {
  if (frame.k === "ui") return `ui ${frame.id || ""}`
  if (frame.k === "state") return `screen ${frame.screen || ""}`
  if (frame.k === "hint") return `hint ${frame.target || ""}`
  if (frame.k === "found") return `found ${frame.obj || ""}`
  return frame.label || frame.k
}

function hexAlpha(hex, alpha) {
  const n = parseInt(hex.slice(1), 16)
  const r = (n >> 16) & 255
  const g = (n >> 8) & 255
  const b = n & 255
  return `rgba(${r},${g},${b},${alpha})`
}
